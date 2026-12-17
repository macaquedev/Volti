#!/usr/bin/env python3
"""Inspect or control the foreground app on one tunneled iPad. Use full-resolution screenshot pixels."""
import argparse
import asyncio
import json
import os
from pathlib import Path
import sys

from device import use_mobiledevice


def index(value):
    n = int(value)
    if n < 0:
        raise argparse.ArgumentTypeError("expected a non-negative index")
    return n


async def inspect_elements(service, args):
    items = []
    matches = 0
    async for focus in service.iter_elements():
        if focus.element is None:
            continue
        caption = focus.caption or ""
        i = len(items)
        items.append({"i": i, "caption": caption})
        selected = args.command == "pressidx" and i == args.index
        if args.command == "press" and args.text.casefold() in caption.casefold():
            selected = matches == args.nth
            matches += 1
        if selected:
            # Send the action while the matching element still has inspector focus.
            await service.perform_press(focus.element.identifier)
            print(f"Press requested for {caption!r}. Verify the result with a screenshot or osctl state.")
            return
        if len(items) >= 400:
            break
    if args.command != "items":
        sys.exit(f"No match among {len(items)} elements")
    print(json.dumps(items, ensure_ascii=False, indent=2))


def seconds(value):
    duration = float(value)
    if not 0 < duration <= 10:
        raise argparse.ArgumentTypeError("expected a duration in (0, 10] seconds")
    return duration


def touch_points(display, pixels, rotation):
    """Map upright PNG pixels to normalized Indigo coordinates. Validate the entire gesture first."""
    orientation = display.get("currentOrientation")
    size = (display.get("currentMode") or {}).get("size") or display.get("nativeSize")
    if (
        display.get("external") or not display.get("primary")
        or orientation not in ("rot0", "rot90", "rot180", "rot270")
        or not isinstance(size, (list, tuple)) or len(size) != 2
        or not all(isinstance(n, (int, float)) and n > 0 and float(n).is_integer() for n in size)
    ):
        raise ValueError("cannot determine primary display orientation and pixel dimensions")
    width, height = map(int, size)
    if orientation in ("rot90", "rot270"):
        width, height = height, width
    # The display stream's rotation is not the digitizer's rotation. This is the
    # measured portrait mapping on our iPad. Require calibration everywhere else.
    if rotation is None:
        if (orientation, display.get("nativeOrientation")) != ("rot90", "rot270") or width >= height:
            raise ValueError("uncalibrated orientation; supply --rotation after checking the touch mapping")
        rotation = 0
    points = []
    for x, y in zip(pixels[::2], pixels[1::2]):
        if not (0 <= x < width and 0 <= y < height):
            raise ValueError(f"({x}, {y}) outside {width}x{height} screenshot")
        u, v = x / width, y / height
        for _ in range(rotation // 90):
            u, v = 1 - v, u
        points.extend((u, v))
    return tuple(points)


async def held_drag(hid, points, args):
    """Keep contact through long-press recognition and the drop."""
    from pymobiledevice3.remote.core_device.hid_service import (
        DIGITIZER_EVENT_END, DIGITIZER_EVENT_POSITION, DIGITIZER_EVENT_START,
    )

    x, y, end_x, end_y = points
    last = (x, y)
    await hid.send_digitizer(*last, DIGITIZER_EVENT_START)
    try:
        await asyncio.sleep(args.hold)
        for step in range(1, args.steps + 1):
            await asyncio.sleep(args.duration / args.steps)
            t = step / args.steps
            position = (x + (end_x - x) * t, y + (end_y - y) * t)
            await hid.send_digitizer(*position, DIGITIZER_EVENT_POSITION)
            last = position
        # Give the drop target a moment to accept the dragged item.
        await asyncio.sleep(0.12)
    finally:
        await hid.send_digitizer(*last, DIGITIZER_EVENT_END)


async def gesture(device, args):
    from pymobiledevice3.remote.core_device.device_info import DeviceInfoService, select_display
    from pymobiledevice3.remote.core_device.hid_service import IndigoHIDService

    async with DeviceInfoService(device) as info:
        display = select_display(await info.get_display_info())
    pixels = [args.x, args.y]
    if args.command == "drag":
        pixels.extend([args.x2, args.y2, *(args.second or [])])
    points = touch_points(display, pixels, args.rotation)
    async with IndigoHIDService(device) as hid:
        if args.command == "drag" and args.hold:
            await held_drag(hid, points, args)
        elif args.command == "drag":
            await hid.drag(*points[:4], steps=args.steps, duration=args.duration, second=points[4:] or None)
        else:
            await hid.tap(*points, hold=args.hold)
            if args.double:
                await asyncio.sleep(0.08)
                await hid.tap(*points, hold=args.hold)


def png(image):
    # Check the signature and final IEND chunk without decoding or stripping color profiles.
    if (
        not isinstance(image, (bytes, bytearray))
        or not image.startswith(b"\x89PNG\r\n\x1a\n")
        or not image.endswith(b"IEND\xae\x42\x60\x82")
    ):
        raise ValueError("device returned an incomplete PNG")
    return image


async def core_screenshot(device):
    from pymobiledevice3.remote.core_device.screen_capture_service import ScreenCaptureService

    async with ScreenCaptureService(device) as service:
        result = await service.capture_screenshot()
        return png(result.get("image"))


async def screenshot(device):
    from pymobiledevice3.exceptions import PyMobileDevice3Exception

    try:
        return await asyncio.wait_for(core_screenshot(device), timeout=7)
    except (ImportError, OSError, asyncio.TimeoutError, PyMobileDevice3Exception, ValueError) as error:
        from pymobiledevice3.services.dvt.instruments.dvt_provider import DvtProvider
        from pymobiledevice3.services.dvt.instruments.screenshot import Screenshot

        print(f"CoreDevice unavailable ({str(error) or type(error).__name__}), trying DVT", file=sys.stderr)
        async with DvtProvider(device) as dvt, Screenshot(dvt) as service:
            return png(await service.get_screenshot())


def parse_args(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command")
    sub.add_parser("items", help="list captions and indices")
    press = sub.add_parser("press", help="request activation by caption substring")
    press.add_argument("text")
    press.add_argument("--nth", type=index, default=0)
    sub.add_parser("pressidx", help="request activation by index").add_argument("index", type=index)
    sub.add_parser("shot", help="write a native PNG to $SHOTS or the Volti cache").add_argument("name")
    tap = sub.add_parser("tap", help="tap X Y once, twice or with a hold")
    drag = sub.add_parser("drag", help="drag from X Y to X2 Y2, optionally with a second finger")
    for command in (tap, drag):
        command.add_argument("x", type=int, help="full-size screenshot pixels from the left")
        command.add_argument("y", type=int, help="full-size screenshot pixels from the top")
        command.add_argument("--rotation", type=int, choices=(0, 90, 180, 270),
                             help="clockwise correction from screenshot to Indigo (default: calibrated portrait)")
    mode = tap.add_mutually_exclusive_group()
    mode.add_argument("--double", action="store_true", help="tap twice in one session")
    mode.add_argument("--hold", type=seconds, default=0.05, help="seconds to hold the touch (default 0.05)")
    drag.add_argument("x2", type=int)
    drag.add_argument("y2", type=int)
    drag.add_argument("--duration", type=seconds, default=0.3, help="drag time in seconds (default 0.3)")
    drag.add_argument("--steps", type=int, default=20, help="number of interpolated moves (default 20)")
    mode = drag.add_mutually_exclusive_group()
    mode.add_argument("--hold", type=seconds, help="long-press for this many seconds before dragging")
    mode.add_argument("--second", type=int, nargs=4, metavar=("X", "Y", "X2", "Y2"),
                      help="second finger start and end pixels for a pinch")
    args = parser.parse_args(argv)
    args.command = args.command or "items"
    if args.command == "drag" and not 1 <= args.steps <= 600:
        parser.error("--steps must be between 1 and 600")
    if args.command == "shot" and (not args.name or Path(args.name).name != args.name):
        parser.error("use a screenshot name and set SHOTS for the directory")
    return args


async def run(args):
    from pymobiledevice3.tunneld.api import get_tunneld_devices

    devices = await get_tunneld_devices()
    try:
        if len(devices) != 1:
            raise ValueError("expected exactly one device in pymobiledevice3 tunneld")
        device = devices[0]
        if args.command == "shot":
            cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
            directory = Path(os.environ.get("SHOTS") or cache / "volti" / "shots")
            path = directory / f"{args.name}.png"
            image = await screenshot(device)
            directory.mkdir(parents=True, exist_ok=True)
            path.write_bytes(image)
            print(path)
        elif args.command in ("tap", "drag"):
            await gesture(device, args)
        else:
            from pymobiledevice3.services.accessibilityaudit import AccessibilityAudit

            async with AccessibilityAudit(device) as service:
                await inspect_elements(service, args)
    finally:
        await asyncio.gather(*(device.close() for device in devices), return_exceptions=True)


def main():
    args = parse_args()
    use_mobiledevice()
    from pymobiledevice3.exceptions import PyMobileDevice3Exception

    try:
        asyncio.run(asyncio.wait_for(run(args), timeout=25))
    except asyncio.TimeoutError:
        sys.exit("iPad operation timed out. Check the foreground state before retrying.")
    except (ValueError, OSError, ImportError, PyMobileDevice3Exception) as error:
        sys.exit(f"iPad operation failed: {error}")


if __name__ == "__main__":
    main()
