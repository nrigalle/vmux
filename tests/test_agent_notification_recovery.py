#!/usr/bin/env python3
"""Exercise ordinary Claude notices and Codex recovery with the real hook CLI."""

import json
import os
import subprocess
import tempfile
import time
import unittest
import uuid
from pathlib import Path

from agent_notification_test_utils import journal_draft
from test_agent_stop_failure_one_time import SlowFirstRowServer
from test_claude_hook_stop_last_assistant import resolve_cmux_cli


class RecoverySocketServer(SlowFirstRowServer):
    """Delay target resolution so separately sampled hook times must differ."""

    def _response_for(self, line):
        """Acknowledge target lookup after the hook has recorded its start time."""
        if line.startswith('{') and json.loads(line).get('method') == 'agent.resolve_delivery_target':
            time.sleep(0.05)
        return super()._response_for(line)


class NotificationRecoveryTests(unittest.TestCase):
    """Record hook rows for both producer assertions and Swift consumer tests."""

    def capture(self, provider):
        """Run an isolated hook sequence and retain its wire rows for reconciliation."""
        workspace, surface = (str(uuid.uuid4()).upper() for _ in range(2))
        with RecoverySocketServer(workspace, surface) as server, tempfile.TemporaryDirectory() as home:
            env = {
                'HOME': home, 'PATH': '/usr/bin:/bin', 'TMPDIR': home,
                'CMUX_SOCKET_PATH': server.socket_path, 'CMUX_WORKSPACE_ID': workspace,
                'CMUX_SURFACE_ID': surface, 'CMUX_AGENT_HOOK_STATE_DIR': home + '/hooks',
                'CMUX_CLAUDE_HOOK_STATE_PATH': home + '/claude.json',
                'CMUX_CODEX_TURN_LEDGER_PATH': home + '/ledger.json',
                'CMUX_CLI_SENTRY_DISABLED': '1', 'CMUX_CLAUDE_HOOK_SENTRY_DISABLED': '1',
            }
            session = 'session-' + uuid.uuid4().hex

            def hook(action, payload):
                """Execute a hook without inheriting any live app or provider paths."""
                args = ['claude-hook', action] if provider == 'claude' else ['hooks', 'codex', action]
                result = subprocess.run([resolve_cmux_cli(), '--socket', server.socket_path, *args],
                                        input=json.dumps(dict(session_id=session, cwd=home, **payload)),
                                        env=env, text=True, capture_output=True, timeout=20)
                self.assertEqual(result.returncode, 0, result.stderr)

            hook('prompt-submit', {'turn_id': 'turn-a'})
            start = len(server.commands)
            if provider == 'claude':
                hook('notification', {'hook_event_name': 'Notification', 'notification_type': 'plugin',
                                      'message': 'build failed'})
            else:
                transcript = Path(home) / 'transcript.jsonl'
                transcript.write_text(json.dumps({'type': 'event_msg', 'payload': {
                    'type': 'task_complete', 'turn_id': 'turn-a', 'last_agent_message': 'Done.'}}) + '\n')
                hook('stop', {'hook_event_name': 'Stop', 'turn_id': 'turn-b', 'transcript_path': str(transcript),
                              'type': 'error', 'message': 'Provider unavailable.'})
            rows = [draft for command in server.commands[start:] if (draft := journal_draft(command))]
            target = os.environ.get('CMUX_RECOVERY_FIXTURES')
            if target:
                Path(target).mkdir(parents=True, exist_ok=True)
                (Path(target) / (provider + '.json')).write_text(json.dumps(rows, indent=2) + '\n')
            print(provider, [(r['kind'], r['occurred_at_ms'], r.get('native_event')) for r in rows])
            return rows

    def test_claude_prose_error_is_an_ordinary_message(self):
        """Failure words in an ordinary Notification never report a provider failure."""
        rows = self.capture('claude')
        self.assertEqual(len(rows), 2)
        self.assertEqual([r['kind'] for r in rows], ['agent.message.published'] * 2)
        self.assertEqual(rows[-1]['attention']['notification']['body'], 'build failed')

    def test_codex_cleanup_and_failure_share_the_hook_time(self):
        """A missed prompt cannot put cleanup ahead of its following error in causal time."""
        rows = self.capture('codex')
        cleanup = [r for r in rows if r.get('native_event') == 'transcript-terminal']
        failures = [r for r in rows if r['kind'] == 'agent.error.reported']
        self.assertEqual(len(cleanup), 1, rows)
        self.assertEqual(len(failures), 2, rows)
        self.assertEqual(cleanup[0]['occurred_at_ms'], failures[0]['occurred_at_ms'])


if __name__ == '__main__':
    unittest.main()
