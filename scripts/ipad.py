#!/home/user/.local/share/uv/tools/pymobiledevice3/bin/python
"""Drive any foreground iPad app through the accessibility inspector.

Usage:
  ipad.py items                     list focusable elements (caption + index)
  ipad.py press <text> [--nth N]    press the Nth element whose caption contains text
  ipad.py pressidx <index>          press element by index from `items`
"""
import asyncio
import json
import sys

from pymobiledevice3.tunneld.api import get_tunneld_devices
from pymobiledevice3.services.accessibilityaudit import AccessibilityAudit


async def elements(service):
    found = []
    async for focus in service.iter_elements():
        if focus.element is not None:
            found.append((focus.caption or "", focus.element.identifier))
        if len(found) > 400:
            break
    return found


async def main(argv):
    devices = await get_tunneld_devices()
    if not devices:
        sys.exit("no tunneld device; start: sudo pymobiledevice3 remote tunneld -d")
    async with AccessibilityAudit(devices[0]) as service:
        found = await elements(service)
        command = argv[0] if argv else "items"
        if command == "items":
            print(json.dumps([{"i": i, "caption": c} for i, (c, _) in enumerate(found)], indent=0, ensure_ascii=False))
            return
        if command == "pressidx":
            caption, ident = found[int(argv[1])]
        else:
            needle = argv[1].lower()
            nth = int(argv[argv.index("--nth") + 1]) if "--nth" in argv else 0
            matches = [(c, e) for c, e in found if needle in c.lower()]
            if len(matches) <= nth:
                sys.exit(f"no element matching {argv[1]!r}; captions: {[c for c, _ in found]}")
            caption, ident = matches[nth]
        await service.perform_press(ident)
        print(f"pressed: {caption}")


asyncio.run(main(sys.argv[1:]))
