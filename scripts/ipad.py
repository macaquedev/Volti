#!/usr/bin/env python3
"""Inspect the foreground app. Press requires app support, so verify the result separately."""
import argparse
import asyncio
import json
import sys

from device import use_mobiledevice

use_mobiledevice()

from pymobiledevice3.tunneld.api import get_tunneld_devices
from pymobiledevice3.services.accessibilityaudit import AccessibilityAudit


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


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command")
    sub.add_parser("items", help="list captions and indices")
    press = sub.add_parser("press", help="request activation by caption substring")
    press.add_argument("text")
    press.add_argument("--nth", type=index, default=0)
    sub.add_parser("pressidx", help="request activation by index").add_argument("index", type=index)
    args = parser.parse_args()
    args.command = args.command or "items"
    devices = await get_tunneld_devices()
    if len(devices) != 1:
        sys.exit("expected exactly one device in pymobiledevice3 tunneld")
    async with AccessibilityAudit(devices[0]) as service:
        await inspect_elements(service, args)


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except TimeoutError:
        sys.exit("No accessibility focus events. Reveal the app controls or use ipadshot and ipadtap.")
