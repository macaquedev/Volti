"""Shared interpreter selection for USB and accessibility clients."""
import importlib.util
import os
from pathlib import Path
import shutil
import sys


def use_mobiledevice():
    if importlib.util.find_spec("pymobiledevice3"):
        return
    cli = shutil.which("pymobiledevice3")
    if cli:
        python = Path(cli).resolve().with_name("python")
        if python.exists() and str(python) != sys.executable:
            os.execv(python, [str(python), *sys.argv])
    sys.exit("Install pymobiledevice3 with uv tool install pymobiledevice3")
