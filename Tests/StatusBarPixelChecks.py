"""Offline checks for scripts/compare-status-bars. Fixtures are drawn in memory."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import runpy
from tempfile import TemporaryDirectory

from PIL import Image, ImageDraw


tool = runpy.run_path(str(Path(__file__).resolve().parents[1] / "scripts/compare-status-bars"))


def sample(path, clock="white", wifi="white", background=130, shifted=False):
    image = Image.new("RGB", (2048, 2732), "black")
    draw = ImageDraw.Draw(image)
    draw.rectangle((1024, 0, 2047, 47), fill=(background,) * 3)
    x = 234 if shifted else 70
    if clock:
        for y in (26, 36):
            draw.rectangle((x-1, y-1, x+2, y+2), fill=clock)
        draw.text((x+6, 21), "41" if shifted else "19", fill=clock)
    if wifi:
        x = 1890 if shifted else 1933
        draw.arc((x-16, 21, x+16, 52), 217, 323, fill=wifi, width=4)
        draw.arc((x-10, 28, x+10, 47), 217, 323, fill=wifi, width=4)
        draw.ellipse((x-4, 35, x+4, 41), fill=wifi)
    if shifted:
        draw.rectangle((0, 48, 2047, 2731), fill="white")
        draw.ellipse((1850, 24, 1864, 38), fill="orange")
        draw.rounded_rectangle((1960, 19, 2014, 43), radius=8, fill="green")
        draw.text((1969, 20), "98", fill="white")
    image.save(path)
    return tool["inspect"](path)


def check(ref, actual, result, hidden=False):
    with redirect_stdout(StringIO()) as output:
        code = tool["compare"](ref, actual, 8, hidden)
    assert code == result, output.getvalue()


with TemporaryDirectory() as work:
    path = Path(work) / "fixture.png"
    ref = sample(path)
    check(ref, sample(path, shifted=True, background=138), 0)
    check(ref, sample(path, background=139), 1)
    check(ref, sample(path, wifi="black"), 1)
    check(ref, sample(path, clock=None, shifted=True), 1)
    check(ref, sample(path, wifi=None), 1)
    blank = sample(path, clock=None, wifi=None)
    check(ref, blank, 1)
    check(blank, blank, 2)
    check(blank, blank, 0, hidden=True)
    check(blank, ref, 1, hidden=True)
    Image.new("RGB", (512, 683)).save(path)
    try:
        tool["inspect"](path)
    except ValueError:
        pass
    else:
        raise AssertionError("Accepted a scaled screenshot")
print("PASS: independent glyphs, changing digits, indicators, tolerance, missing status and scaled input")
