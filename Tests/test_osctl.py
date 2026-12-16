"""Transport checks without a paired iPad or pymobiledevice3."""
from pathlib import Path
import runpy
import socket
import sys
import unittest
from unittest.mock import AsyncMock, Mock, patch

scripts = Path(__file__).resolve().parents[1] / "scripts"
with patch.object(sys, "path", [str(scripts), *sys.path]):
    client_api = runpy.run_path(str(scripts / "osctl"))
request = client_api["request"]


class TransportTests(unittest.TestCase):
    def exchange(self, reply):
        client, peer = socket.socketpair()
        connect = AsyncMock(return_value=client)
        with client, peer, patch.dict(request.__globals__, connect=connect, use_mobiledevice=lambda: None):
            peer.sendall(reply)
            peer.shutdown(socket.SHUT_WR)
            try:
                return request({"cmd": "swipe", "direction": "left"}, timeout=1)
            finally:
                connect.assert_awaited_once()
                self.assertEqual(peer.recv(1024), b'{"cmd": "swipe", "direction": "left"}\n')

    def test_reads_one_line(self):
        self.assertEqual(self.exchange(b'{"ok":true}\n'), {"ok": True})

    def test_lost_or_malformed_reply_does_not_replay_swipe(self):
        for reply in (b"", b'{"ok":true}', b"bad json\n"):
            with self.subTest(reply=reply), self.assertRaisesRegex(client_api["RemoteError"], "may have run"):
                self.exchange(reply)

    def test_wait_only_reads_state_and_requires_explicit_null(self):
        args = client_api["build_parser"]().parse_args(["wait", "menu=null", "page=2"])
        ready = {"ok": True, "page": 2, "menu": None}
        read = Mock(side_effect=[client_api["RemoteError"]("starting"), {"ok": True, "page": 2}, ready])
        output = Mock()
        with patch.dict(request.__globals__, request=read, emit=output):
            args.run(args)
        output.assert_called_once_with(ready)
        self.assertEqual([call.args[0] for call in read.call_args_list], [{"cmd": "state"}] * 3)
