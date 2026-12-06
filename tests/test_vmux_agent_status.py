#!/usr/bin/env python3
"""Exercise the Vmux status CLI on a private app socket."""

import json
import os
from pathlib import Path
import socketserver
import subprocess
import tempfile
import threading
import unittest


class AgentStatusTest(unittest.TestCase):
    def test_json_is_the_structured_snapshot_from_the_app(self):
        snapshot = {
            "surfaces": [
                {
                    "workspace_id": "4BD629BA-E63C-42B7-B557-8F13BFF09192",
                    "surface_id": "C69CEE0E-6FD0-43B9-BB2D-95537A12DDFD",
                    "surface_ref": "surface:12",
                    "state": "needs-you",
                    "source": "osc",
                    "kind": "permission",
                },
                {
                    "workspace_id": "4BD629BA-E63C-42B7-B557-8F13BFF09192",
                    "surface_id": "9219224A-EDB7-4A16-A8CB-64A5EEB76BB9",
                    "surface_ref": "surface:13",
                    "state": "working",
                    "source": "hook",
                    "kind": None,
                },
            ]
        }
        requests = []

        class App(socketserver.StreamRequestHandler):
            def handle(self):
                for line in self.rfile:
                    if not line.startswith(b"{"):
                        self.wfile.write(b"OK\n")
                        continue
                    request = json.loads(line)
                    requests.append(request["method"])
                    reply = {"id": request["id"], "ok": True, "result": snapshot}
                    self.wfile.write(json.dumps(reply).encode() + b"\n")

        with tempfile.TemporaryDirectory(prefix="vmux-status-", dir="/tmp") as directory:
            path = str(Path(directory) / "app.sock")
            with socketserver.UnixStreamServer(path, App) as server:
                thread = threading.Thread(target=server.serve_forever)
                thread.start()
                try:
                    environment = {
                        key: value
                        for key, value in os.environ.items()
                        if not key.startswith(("CMUX_", "VMUX_"))
                    }
                    environment["CMUX_CLI_SENTRY_DISABLED"] = "1"
                    result = subprocess.run(
                        [os.environ["CMUX_CLI_BIN"], "--socket", path, "status", "--json"],
                        env=environment,
                        capture_output=True,
                        text=True,
                        timeout=10,
                    )
                finally:
                    server.shutdown()
                    thread.join()

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(requests, ["system.agent_status"])
        self.assertEqual(json.loads(result.stdout), snapshot)


if __name__ == "__main__":
    unittest.main()
