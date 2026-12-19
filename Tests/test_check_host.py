"""Exercise the host runner using local stand-ins for the child checks."""
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest


class HostChecks(unittest.TestCase):
    def test_storage_check_inputs(self):
        helper = Path(__file__).resolve().parents[1] / "scripts/sync-check-inputs"
        publish = runpy.run_path(str(helper))["publish"]
        with tempfile.TemporaryDirectory() as folder:
            package = Path(folder) / "host"
            stage = Path(folder) / "stage"
            sources = Path("Sources/Checks")
            (stage / sources).mkdir(parents=True)
            main = sources / "main.swift"
            obsolete = sources / "Old.swift"
            for file in (Path("Package.swift"), main, obsolete):
                (stage / file).write_text("first")
            publish(stage, package)
            for file in (Path("Package.swift"), main):
                os.utime(package / file, (1, 1))
                (stage / file).write_text("first" if file == Path("Package.swift") else "other")
                os.utime(stage / file, (1, 1))
            # Changed bytes with identical sizes and times must still propagate.
            publish(stage, package)
            self.assertEqual((package / "Package.swift").stat().st_mtime, 1)
            self.assertEqual((package / main).read_text(), "other")
            self.assertGreater((package / main).stat().st_mtime, 1)
            self.assertFalse((package / obsolete).exists())
            with self.assertRaises(ValueError):
                publish(stage, package)
            self.assertTrue((package / main).is_file())

    def test_assertions_survive_optimized_parent(self):
        with tempfile.TemporaryDirectory() as folder:
            scripts = Path(folder) / "scripts"
            scripts.mkdir()
            runner = scripts / "check-host"
            helpers = Path(__file__).resolve().parents[1] / "scripts"
            shutil.copyfile(helpers / runner.name, runner)
            shutil.copyfile(helpers / "pdf_host.py", scripts / "pdf_host.py")
            check = scripts / "check-pdf-layout"
            check.write_text('#!/usr/bin/env python3\nassert False, "fixture mismatch"\n')
            check.chmod(0o700)
            result = subprocess.run([sys.executable, runner, "pdf-layout"],
                                    env={**os.environ, "PYTHONOPTIMIZE": "1"},
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1)
            self.assertIn("AssertionError: fixture mismatch", result.stdout)
            self.assertIn("Failed checks: pdf-layout", result.stderr)


if __name__ == "__main__":
    unittest.main()
