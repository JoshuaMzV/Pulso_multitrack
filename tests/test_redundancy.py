import unittest
from unittest.mock import patch

from flask import Flask
from backend.routes import redundancy


class RedundancyTests(unittest.TestCase):
    def _make_client(self):
        app = Flask(__name__)
        app.register_blueprint(redundancy.app)
        return app.test_client()

    def test_pair_start_and_ack_from_backup(self):
        client = self._make_client()
        fingerprint = 'a' * 64
        code = ''

        def send(action, device='primary-1', **fields):
            return client.post('/api/redundancy', json={
                'action': action, 'code': code, 'device': device,
                'fingerprint': fingerprint, **fields
            })

        with patch.object(redundancy, 'rooms', {}), \
             patch.object(redundancy, 'get_auth_user', return_value={'id': 1}), \
             patch.object(redundancy, 'clock_ms', return_value=1000) as clock:
            code = send('create').json['code']
            self.assertEqual(send('start').status_code, 409)
            self.assertEqual(send('join', 'backup-01', fingerprint='b' * 64).status_code, 409)
            self.assertTrue(send('join', 'backup-01').json['connected'])
            self.assertEqual(send('start').json['start'], 4000)
            clock.return_value = 4100
            send('poll', 'backup-01')
            proposed = send('jump', tickMs=125, command={
                'executeAt': 32, 'songId': 'song', 'sectionId': '1'
            })
            self.assertFalse(proposed.json['ack'])
            self.assertEqual(send('ack', seq=1).status_code, 409)
            self.assertEqual(send('poll', 'backup-01').json['jump']['executeAt'], 32)
            self.assertTrue(send('ack', 'backup-01', seq=1).json['ack'])
            self.assertTrue(send('poll').json['ack'])

            # Segundo salto permitido en la misma sala
            clock.return_value = 5000
            send('poll')
            clock.return_value = 6000
            send('poll', 'backup-01')
            second = send('jump', tickMs=125, command={
                'executeAt': 64, 'songId': 'song', 'sectionId': '2'
            })
            self.assertEqual(second.status_code, 200)
            self.assertEqual(second.json['jump']['seq'], 2)
            self.assertTrue(send('ack', 'backup-01', seq=2).json['ack'])

    def test_group_pairing_takeover_and_auto_failover(self):
        client = self._make_client()
        fingerprint = 'c' * 64
        leader = {'id': 10, 'role': 'user', 'grupo_id': 'grp-1'}
        member = {'id': 11, 'role': 'user', 'grupo_id': 'grp-1'}
        outsider = {'id': 12, 'role': 'user', 'grupo_id': 'grp-2'}
        current_user = [leader]

        def post(action, device, code='', **fields):
            return client.post('/api/redundancy', json={
                'action': action, 'code': code, 'device': device,
                'fingerprint': fingerprint, **fields
            })

        with patch.object(redundancy, 'rooms', {}), \
             patch.object(redundancy, 'get_auth_user', side_effect=lambda: current_user[0]), \
             patch.object(redundancy, 'clock_ms', return_value=1000) as clock:
            res_create = post('create', 'device-leader', songId='song-1')
            self.assertEqual(res_create.status_code, 200)
            code = res_create.json['code']
            self.assertTrue(res_create.json['isAudioActive'])

            # Otro grupo no puede entrar
            current_user[0] = outsider
            self.assertEqual(post('join', 'device-outsider', code=code).status_code, 404)

            # Miembro del mismo grupo sí puede entrar
            current_user[0] = member
            res_join = post('join', 'device-member', code=code)
            self.assertEqual(res_join.status_code, 200)
            self.assertTrue(res_join.json['connected'])
            self.assertFalse(res_join.json['isAudioActive'])

            # Líder arranca reproducción
            current_user[0] = leader
            self.assertEqual(post('start', 'device-leader', code=code).status_code, 200)

            # Takeover manual hacia respaldo
            current_user[0] = member
            res_take = post('takeover', 'device-member', code=code)
            self.assertEqual(res_take.status_code, 200)
            self.assertTrue(res_take.json['isAudioActive'])
            self.assertEqual(res_take.json['activeRole'], 'backup')

            # Líder al hacer poll ahora ve que debe silenciarse
            current_user[0] = leader
            res_poll_leader = post('poll', 'device-leader', code=code)
            self.assertFalse(res_poll_leader.json['isAudioActive'])

            # Si backup deja de responder >= 1500ms ya reproduciendo, auto-failover devuelve control al líder
            clock.return_value = 6000
            res_failover = post('poll', 'device-leader', code=code)
            self.assertTrue(res_failover.json['isAudioActive'])
            self.assertEqual(res_failover.json['activeRole'], 'primary')
            self.assertEqual(post('stop', 'device-leader', code=code).status_code, 200)
