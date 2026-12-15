import io
import json
import os
import subprocess
import unittest
from unittest.mock import Mock, patch

from test_dashboard import collector
from test_dashboard_files import node, server


class ServiceTests(unittest.TestCase):
    def request(self, payload, **headers):
        body = json.dumps(payload).encode()
        handler = Mock(path='/api/service', rfile=io.BytesIO(body))
        handler.headers = {'Content-Type': 'application/json', 'X-Dashboard-Request': '1',
                           'Content-Length': str(len(body)), **headers}
        with patch.dict(server.NODES, rs1={'ip': '192.0.2.1', 'protected': True}):
            server.Handler.do_POST(handler)
        return handler

    def test_service_requests_are_scoped_to_known_nodes_and_actions(self):
        for action in ('start', 'stop'):
            self.request({'node': 'rs1', 'action': action}).change_service.assert_called_once_with('rs1', action)
        for payload in ({'node': 'rs1', 'action': 'restart'}, {'node': 'other', 'action': 'stop'}, []):
            handler = self.request(payload)
            handler.change_service.assert_not_called()
            self.assertEqual(handler.reply.call_args.args[0], 400)
        handler = self.request({'node': 'rs1', 'action': 'stop'}, **{'Sec-Fetch-Site': 'cross-site'})
        handler.change_service.assert_not_called()
        self.assertEqual(handler.reply.call_args.args[0], 403)

    def test_control_conflicts_errors_and_retry(self):
        handler = Mock()
        with patch.dict(server.NODES, rs1={'ip': '192.0.2.1'}), patch.object(server.subprocess, 'run') as run:
            with patch.object(server, 'SERVICE_CHANGES', {'rs1'}):
                server.Handler.change_service(handler, 'rs1', 'stop')
                self.assertEqual(handler.reply.call_args.args[0], 409)
                run.assert_not_called()
            run.side_effect = subprocess.TimeoutExpired('ssh', 325)
            server.Handler.change_service(handler, 'rs1', 'stop')
            self.assertEqual(handler.reply.call_args.args[0], 504)
            run.side_effect = None
            run.return_value = subprocess.CompletedProcess([], 1, '', 'Unit failed')
            server.Handler.change_service(handler, 'rs1', 'stop')
            self.assertEqual(handler.reply.call_args.args, (502, {'error': 'Unit failed'}))
            run.return_value = subprocess.CompletedProcess([], 0, '', '')
            for action, expected in [('start', 'active'), ('stop', 'inactive')]:
                server.Handler.change_service(handler, 'rs1', action)
                self.assertEqual(run.call_args.args[0][-2:], ['root@192.0.2.1', 'service ' + action])
                status, result = handler.reply.call_args.args
                self.assertEqual((status, result['service']), (200, expected))

    def test_forced_command_only_controls_logoscore(self):
        for action in ('start', 'stop'):
            with patch.dict(os.environ, SSH_ORIGINAL_COMMAND='service ' + action), patch.object(node.subprocess, 'run') as run:
                node.main()
                self.assertEqual(run.call_args.args[0], ['systemctl', action, 'logoscore.service'])
                self.assertTrue(run.call_args.kwargs['check'])
        for command in ('service restart', 'service stop nginx', 'service stop;reboot'):
            with patch.dict(os.environ, SSH_ORIGINAL_COMMAND=command), patch.object(node.subprocess, 'run') as run:
                with self.assertRaises(ValueError):
                    node.main()
                run.assert_not_called()

    def test_stopped_snapshot_requires_no_debug_response(self):
        response = subprocess.CompletedProcess([], 0, '{"service":"inactive","version":"1.2.3"}', '')
        with patch.object(collector.subprocess, 'run', return_value=response):
            result = collector.collect({'name': 'rs1', 'ip': '192.0.2.1'})
        self.assertEqual(result['service'], 'inactive')
        self.assertFalse(result['ok'])
        self.assertNotIn('error', result)
