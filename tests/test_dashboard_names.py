import io
import json
import os
import subprocess
import unittest
from unittest.mock import Mock, patch

from test_dashboard_files import node, server


class NameServiceTests(unittest.TestCase):
    def request(self, data):
        handler = Mock(path='/api/resolve')
        body = json.dumps(data).encode()
        handler.headers = {'X-Dashboard-Request': '1', 'Content-Type': 'application/json',
                           'Content-Length': str(len(body))}
        handler.rfile = io.BytesIO(body)
        with patch.dict(server.NODES, mp={'protected': False}, rs={'protected': True}):
            server.Handler.do_POST(handler)
        return handler

    def test_api_dispatches_lookup_only_for_valid_target_and_key(self):
        self.request({'node': 'mp', 'nameKey': 'zABC'}).resolve.assert_called_once_with('mp', 'zABC')
        for host, key in [('mp', 'a b'), ('rs', 'zABC'), ('missing', 'zABC'), ('mp', None)]:
            handler = self.request({'node': host, 'nameKey': key})
            handler.resolve.assert_not_called()
            self.assertEqual(handler.reply.call_args.args[0], 400)

    def test_resolver_returns_empty_lookup_or_node_failure(self):
        for code, output, status in [(0, '{"cid":""}', 200), (1, '', 502), (0, '{}', 502)]:
            handler = Mock()
            reply = subprocess.CompletedProcess([], code, output, 'Node lookup failed')
            with patch.object(server, 'ssh', return_value=[]), patch.object(server.subprocess, 'run', return_value=reply):
                server.Handler.resolve(handler, 'mp', 'zABC')
            self.assertEqual(handler.reply.call_args.args[0], status)
            if status == 200:
                self.assertEqual(handler.reply.call_args.args[1], {'cid': ''})

    def test_node_validates_name_before_network_lookup(self):
        with patch.dict(os.environ, SSH_ORIGINAL_COMMAND='resolve dataset'), patch.object(node, 'call', return_value=False) as check, patch.object(node, 'name_operation') as lookup:
            with self.assertRaisesRegex(ValueError, 'valid name CID'):
                node.main()
            check.assert_called_once_with('isNameKey', 'dataset')
            lookup.assert_not_called()


class CatalogNameTests(unittest.TestCase):
    def setUp(self):
        self.config = {'protected': True, 'files': [
            {'id': 'random', 'label': 'Random file · 200 MiB', 'cid': 'file1'},
            {'id': 'book', 'label': 'Farewell to Westphalia', 'cid': 'file2'},
        ]}
        self.random = {'label': 'Random 200MB', 'cid': 'file1', 'nameKey': 'key1'}
        self.book = {'label': 'Farewell to Westphalia', 'cid': 'file2', 'nameKey': 'key2'}

    def test_sync_after_upgrade_then_no_republication(self):
        with patch.object(node, 'call', side_effect=[
                [], [{'cid': 'file1'}], [{'cid': 'file2'}], [self.book, self.random]
        ]), patch.object(node, 'name_operation', side_effect=[self.random, self.book]) as publish:
            restored = node.catalog_names(self.config, sync=True)
            self.assertEqual(node.catalog_names(self.config, sync=True), restored)
            self.assertEqual(publish.call_count, 2)
            self.assertEqual([n['nameKey'] for n in restored], ['key1', 'key2'])

    def test_read_hides_wrong_target_and_unrelated_names_then_sync_repairs_one(self):
        records = [self.random, dict(self.book, cid='old'), dict(self.book, label='other')]
        with patch.object(node, 'call', side_effect=[records, records, [{'cid': 'file2'}]]), \
                patch.object(node, 'name_operation', return_value=self.book) as publish:
            self.assertEqual(node.catalog_names(self.config), [{'label': 'Random 200MB', 'nameKey': 'key1'}])
            publish.assert_not_called()
            node.catalog_names(self.config, sync=True)
            publish.assert_called_once_with('namePublish', ['Farewell to Westphalia', 'file2', '0'],
                                            {'label': 'Farewell to Westphalia', 'cid': 'file2'})

    def test_never_publish_on_other_nodes_or_without_source_manifest(self):
        with patch.object(node, 'call', return_value=[]), patch.object(node, 'name_operation') as publish:
            with self.assertRaises(ValueError):
                node.catalog_names(dict(self.config, protected=False), sync=True)
            with self.assertRaises(RuntimeError):
                node.catalog_names(self.config, sync=True)
            publish.assert_not_called()
