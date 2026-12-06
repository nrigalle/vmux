"""Push app commands to a launch-loaded plugin; keep transport facts only in memory.

The private socket accepts one bounded JSON request per connection. Plugin events
arrive on a pipe. No file is a mailbox or a delivery receipt: saved provider rows
alone establish delivery, and a restarted bridge never replays an input.
"""

import json
import os
from pathlib import Path
import select
import socket
import sys


class Bridge:
    """Own one session's live transport, with at most one app submission outstanding."""

    def __init__(self, endpoint, pipe, team, session, cwd, home):
        """Bind the plugin's actual session to the fresh app-created endpoint."""
        self.endpoint = endpoint
        self.pipe = pipe
        self.team = team
        self.session = session
        units = cwd.encode('utf-16-le')
        project = ''.join(chr(unit) if 48 <= unit <= 57 or 65 <= unit <= 90 or 97 <= unit <= 122 else '-'
                          for unit in (int.from_bytes(units[index:index + 2], 'little') for index in range(0, len(units), 2)))
        self.record = str(Path(home) / 'projects' / project / (session + '.jsonl'))
        self.active = None
        self.pending = None
        self.ended = False
        self.dropped = False
        self.started = None

    def request(self, request):
        """Reject stale recipients before writing anything into the plugin stream."""
        if request.get('team') != self.team or request.get('session') not in (None, self.session):
            raise ValueError('recipient binding changed')
        if request.get('method') == 'submit':
            identity, text = request.get('id'), request.get('text')
            if not isinstance(identity, str) or not isinstance(text, str) or ('#' + identity + ':') not in text:
                raise ValueError('invalid or overlapping submission')
            self.pending = identity
            self.ended = self.dropped = self.started = None
            print(json.dumps({'id': identity, 'text': text}), flush=True)
        elif request.get('method') != 'status':
            raise ValueError('unsupported transport method')
        return dict(team=self.team, session=self.session, record=self.record, active=self.active is not None,
                    pending=self.pending, ended=self.ended, dropped=self.dropped, ready=True)

    def event(self, event):
        """Keep main-loop lifecycle separate from the turn already running at dispatch."""
        if event.get('kind') == 'started':
            self.active = event.get('turn')
            if self.pending is not None and event.get('id') == self.pending:
                self.started = event.get('turn')
        elif event.get('kind') == 'completed':
            if self.active == event.get('turn'):
                self.active = None
            if self.pending is not None and (self.started == event.get('turn') or event.get('reason') in ('aborted', 'error', 'refusal')):
                self.ended = True
        elif event.get('id') == self.pending and event.get('kind') == 'dropped':
            self.dropped = True

    def serve(self):
        """Multiplex private requests and plugin events without polling a mailbox."""
        os.mkfifo(self.pipe, 0o600)
        descriptor = os.open(self.pipe, os.O_RDWR | os.O_NONBLOCK)
        server = socket.socket(socket.AF_UNIX)
        server.bind(self.endpoint)
        os.chmod(self.endpoint, 0o600)
        server.listen(8)
        print(json.dumps({"ready": True}), flush=True)
        events = b''
        try:
            while True:
                readable, _, _ = select.select([server, descriptor], [], [])
                if descriptor in readable:
                    events += os.read(descriptor, 65536)
                    while b'\n' in events:
                        line, events = events.split(b'\n', 1)
                        self.event(json.loads(line))
                if server in readable:
                    connection, _ = server.accept()
                    with connection:
                        connection.settimeout(2)
                        data = b''
                        try:
                            while not data.endswith(b'\n'):
                                chunk = connection.recv(65536)
                                if not chunk or len(data) + len(chunk) > 1024 * 1024:
                                    raise ValueError('incomplete or oversized request')
                                data += chunk
                            answer = self.request(json.loads(data))
                        except (ValueError, OSError):
                            answer = {'error': 'transport request refused'}
                        connection.sendall(json.dumps(answer).encode() + b'\n')
        finally:
            server.close()
            os.close(descriptor)
            for name in (self.endpoint, self.pipe):
                Path(name).unlink(missing_ok=True)


def main():
    """Write one plugin event or run its inherited private listener."""
    if sys.argv[1] == 'event':
        descriptor = os.open(sys.argv[2], os.O_WRONLY | os.O_NONBLOCK)
        try:
            os.write(descriptor, sys.stdin.buffer.read(4096))
        finally:
            os.close(descriptor)
    else:
        Bridge(*sys.argv[2:]).serve()


if __name__ == '__main__':
    main()
