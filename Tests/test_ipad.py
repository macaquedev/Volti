"""Offline input and screenshot checks. No paired device or pymobiledevice3 required."""
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import AsyncMock, MagicMock, call, patch

scripts = Path(__file__).resolve().parents[1] / "scripts"
with patch.object(sys, "path", [str(scripts), *sys.path]):
    import ipad


DISPLAY = dict(primary=True, nativeOrientation="rot270", currentOrientation="rot90",
               nativeSize=[2732.0, 2048.0])
PNG = b"\x89PNG\r\n\x1a\n...iCCP...IEND\xae\x42\x60\x82"


class InputTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.device = AsyncMock()
        self.devices = AsyncMock(return_value=[self.device])
        self.hid, self.core, self.dvt = AsyncMock(), AsyncMock(), AsyncMock()
        self.info = AsyncMock()
        self.info.get_display_info.return_value = dict(displays=[DISPLAY])

        def service(instance):
            factory = MagicMock()
            factory.return_value.__aenter__.return_value = instance
            return factory

        modules = {
            "tunneld.api": dict(get_tunneld_devices=self.devices),
            "exceptions": dict(PyMobileDevice3Exception=RuntimeError),
            "remote.core_device.device_info": dict(DeviceInfoService=service(self.info),
                                                   select_display=lambda info: info["displays"][0]),
            "remote.core_device.hid_service": dict(
                IndigoHIDService=service(self.hid),
                DIGITIZER_EVENT_START="start", DIGITIZER_EVENT_POSITION="move", DIGITIZER_EVENT_END="end",
            ),
            "remote.core_device.screen_capture_service": dict(ScreenCaptureService=service(self.core)),
            "services.dvt.instruments.dvt_provider": dict(DvtProvider=service(object())),
            "services.dvt.instruments.screenshot": dict(Screenshot=service(self.dvt)),
        }
        fakes = patch.dict(sys.modules, {"pymobiledevice3." + key: SimpleNamespace(**values)
                                         for key, values in modules.items()})
        fakes.start()
        self.addCleanup(fakes.stop)

    async def send(self, line):
        await ipad.run(ipad.parse_args(line.split()))

    async def test_taps_share_one_session(self):
        await self.send("tap 512 1366 --double")
        self.assertEqual(self.devices.await_count, 1)
        self.assertEqual(self.hid.tap.await_count, 2)
        self.hid.tap.assert_awaited_with(0.25, 0.5, hold=0.05)
        await self.send("tap 1024 683 --hold 0.8")
        self.hid.tap.assert_awaited_with(0.5, 0.25, hold=0.8)
        self.assertEqual(self.device.close.await_count, 2)

    async def test_input_timeout_does_not_replay(self):
        self.hid.tap.side_effect = TimeoutError()
        with self.assertRaises(TimeoutError):
            await self.send("tap 10 20 --double")
        self.hid.tap.assert_awaited_once()
        self.device.close.assert_awaited_once()

    async def test_pinch_and_invalid_endpoint(self):
        await self.send("drag 512 1366 0 1366 --steps 12 --duration .5 --second 1024 1366 1536 1366")
        self.hid.drag.assert_awaited_once_with(0.25, 0.5, 0, 0.5, steps=12, duration=0.5,
                                              second=(0.5, 0.5, 0.75, 0.5))
        for line in ("tap -1 0", "tap 0 2732", "drag 0 0 1 1 --second 0 0 2048 1"):
            with self.assertRaisesRegex(ValueError, "outside"):
                await self.send(line)
        self.assertEqual(self.hid.drag.await_count, 1)
        self.hid.tap.assert_not_awaited()

    @patch("ipad.asyncio.sleep", new_callable=AsyncMock)
    async def test_hold_then_drag(self, pause):
        await self.send("drag 512 1366 1536 0 --steps 2 --duration .5 --hold .85")
        self.assertEqual(self.hid.send_digitizer.await_args_list, [
            call(.25, .5, "start"), call(.5, .25, "move"), call(.75, 0, "move"), call(.75, 0, "end"),
        ])
        self.assertEqual(pause.await_args_list, [call(.85), call(.25), call(.25), call(.12)])
        self.hid.drag.assert_not_awaited()
        with self.assertRaisesRegex(ValueError, "outside"):
            await self.send("drag 512 1366 2048 0 --hold .7")
        self.assertEqual(self.hid.send_digitizer.await_count, 4)

    @patch("ipad.asyncio.sleep", new_callable=AsyncMock)
    async def test_failed_drag_releases_at_last_accepted_point(self, pause):
        self.hid.send_digitizer.side_effect = [None, None, TimeoutError(), None]
        with self.assertRaises(TimeoutError):
            await self.send("drag 512 1366 1536 0 --steps 2 --hold .85")
        self.hid.send_digitizer.assert_awaited_with(.5, .25, "end")
        self.device.close.assert_awaited_once()

    async def test_uncalibrated_or_invalid_display(self):
        display = dict(DISPLAY, currentMode={"size": [1600, 1200]}, currentOrientation="rot0")
        self.info.get_display_info.return_value = dict(displays=[display])
        with self.assertRaisesRegex(ValueError, "uncalibrated"):
            await self.send("tap 400 600")
        self.hid.tap.assert_not_awaited()
        await self.send("drag 400 600 800 900 --rotation 90")
        self.hid.drag.assert_awaited_once_with(0.5, 0.25, 0.25, 0.5, steps=20, duration=0.3, second=None)
        for change in (dict(external=True), dict(nativeSize=[0, 1]), dict(currentOrientation="unknown")):
            with self.assertRaises(ValueError):
                ipad.touch_points(dict(DISPLAY, **change), [0, 0], 0)

    async def test_one_tunnel_required(self):
        for devices in ([], [self.device, AsyncMock()]):
            self.devices.return_value = devices
            for line in ("tap 1 2", "shot test"):
                with self.assertRaisesRegex(ValueError, "exactly one"):
                    await self.send(line)
        self.info.get_display_info.assert_not_awaited()
        self.core.capture_screenshot.assert_not_awaited()
        self.dvt.get_screenshot.assert_not_awaited()

    async def test_png_bytes_and_fallback(self):
        with TemporaryDirectory() as directory, patch.dict(os.environ, SHOTS=directory), redirect_stdout(StringIO()) as out:
            self.core.capture_screenshot.return_value = {"image": PNG}
            await self.send("shot example")
            path = Path(directory) / "example.png"
            self.assertEqual(out.getvalue().strip(), str(path))
            self.assertEqual(path.read_bytes(), PNG)
            self.dvt.get_screenshot.assert_not_awaited()
            self.core.capture_screenshot.side_effect = [RuntimeError("no DDI"), TimeoutError(), {"image": PNG[:12]}]
            self.dvt.get_screenshot.return_value = PNG
            with redirect_stderr(StringIO()):
                for _ in range(3):
                    path.unlink()
                    await self.send("shot example")
                    self.assertEqual(path.read_bytes(), PNG)
            self.assertEqual(self.dvt.get_screenshot.await_count, 3)

    def test_parse_before_connect(self):
        for args in ("tap 1 2 --hold nan", "tap 1 2 --hold 1 --double", "drag 1 2 3 4 --steps 0",
                     "drag 1 2 3 4 --hold nan", "drag 1 2 3 4 --hold 1 --second 1 2 3 4",
                     "drag 1 2 3 4 --duration -1", "tap 1 2 --rotation 45"):
            with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
                ipad.parse_args(args.split())
        self.devices.assert_not_awaited()
