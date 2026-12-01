"""Regresiones de API y migración, siempre contra datos temporales."""
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
import wave
import zipfile

TEST_ROOT = Path(__file__).resolve().parents[1] / '.test-data'
TEST_ROOT.mkdir(exist_ok=True)
WORKSPACE = tempfile.TemporaryDirectory(prefix='pulso-test-', dir=TEST_ROOT)
os.environ['PULSO_DATA_DIR'] = WORKSPACE.name
from backend.local_server import create_app
from backend.config import SONGS_DIR, TEMP_DIR
from backend.services.imports import process_assembled_zip
from scripts.migrate_data import migrate


class BackendTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = create_app().test_client()
        response = cls.client.post('/api/auth/register', json={
            'username': 'regression-admin', 'password': 'Test-only-password-123!',
            'invite_code': 'PULSO-ADMIN-SETUP'})
        assert response.status_code == 201, response.json

    def login(self):
        result = self.client.post('/api/auth/login', json={
            'username': 'regression-admin', 'password': 'Test-only-password-123!'})
        self.assertEqual(result.status_code, 200)
        return {'Authorization': 'Bearer ' + result.json['token']}

    def test_login_logout_and_setlist_persistence(self):
        headers = self.login()
        self.assertTrue(self.client.get('/api/auth/me', headers=headers).json['authenticated'])
        payload = [{'id': 'test-list', 'name': 'Ensayo', 'songs': [{'id': 'test', 'key': 'E', 'transposeKey': 'D'}]}]
        self.assertEqual(self.client.post('/api/setlists', headers=headers, json=payload).status_code, 200)
        saved = [sl for sl in self.client.get('/api/setlists', headers=headers).json if sl['id'] == 'test-list']
        self.assertEqual(len(saved), 1)
        self.assertEqual(saved[0]['songs'], payload[0]['songs'])
        self.assertTrue(saved[0]['can_edit'])
        self.assertEqual(self.client.get('/api/setlists').json, [])
        self.client.post('/api/auth/logout', headers=headers)
        self.assertFalse(self.client.get('/api/auth/me', headers=headers).json['authenticated'])

    def register(self, username, invite_code, **extra):
        response = self.client.post('/api/auth/register', json={
            'username': username, 'password': 'Test-only-password-123!', 'invite_code': invite_code, **extra})
        self.assertEqual(response.status_code, 201, response.json)
        return {'Authorization': 'Bearer ' + response.json['token']}

    def test_team_setlist_permissions(self):
        """Líder: setlists del equipo; miembro: solo ve las del equipo y gestiona las suyas; admin: todo."""
        admin = self.login()
        code = self.client.post('/api/admin/invite', headers=admin, json={}).json['invite']['code']
        leader = self.register('team-leader', code, group_mode='create', group_name='Alabanza Test')
        member_code = self.client.post('/api/groups/invite', headers=leader, json={}).json['invite']['code']
        member = self.register('team-member', member_code)

        def lists(headers):
            return {sl['name']: sl for sl in self.client.get('/api/setlists', headers=headers).json}

        # El líder crea una setlist del equipo: el miembro la ve pero no puede editarla
        domingo = {'id': 'team-domingo', 'name': 'Domingo', 'songs': [{'id': 'song-a', 'title': 'A'}]}
        self.assertEqual(self.client.post('/api/setlists', headers=leader, json=[domingo]).status_code, 200)
        seen = lists(member)['Domingo']
        self.assertEqual(seen['scope'], 'team')
        self.assertFalse(seen['can_edit'])
        self.assertTrue(lists(leader)['Domingo']['can_edit'])

        # El miembro intenta cambiarla y crea una propia: la del equipo no cambia; la suya es personal
        hacked = dict(seen, name='Domingo', songs=[{'id': 'song-b', 'title': 'B'}])
        mine = {'id': 'member-practice', 'name': 'Mi práctica', 'songs': [{'id': 'song-c', 'title': 'C'}]}
        result = self.client.post('/api/setlists', headers=member, json=[hacked, mine]).json
        self.assertIn('Domingo', result.get('skipped', []))
        member_view = lists(member)
        self.assertEqual([s['id'] for s in member_view['Domingo']['songs']], ['song-a'])
        self.assertEqual(member_view['Mi práctica']['scope'], 'personal')
        self.assertTrue(member_view['Mi práctica']['can_edit'])

        # Las personales del miembro no las ve el líder; el admin ve todo
        self.assertNotIn('Mi práctica', lists(leader))
        self.assertIn('Mi práctica', lists(admin))

        # El miembro guarda sin nada: borra solo lo suyo, nunca la del equipo
        self.client.post('/api/setlists', headers=member, json=[])
        member_view = lists(member)
        self.assertIn('Domingo', member_view)
        self.assertNotIn('Mi práctica', member_view)

        # El líder borra la del equipo sin tocar las personales de los miembros
        self.client.post('/api/setlists', headers=member, json=[mine])
        self.client.post('/api/setlists', headers=leader, json=[])
        member_view = lists(member)
        self.assertNotIn('Domingo', member_view)
        self.assertIn('Mi práctica', member_view)

        # Un miembro no puede crear setlists del equipo aunque lo pida
        forced = {'id': 'member-team', 'name': 'Falsa del equipo', 'scope': 'team', 'songs': []}
        self.client.post('/api/setlists', headers=member, json=list(lists(member).values()) + [forced])
        self.assertEqual(lists(member)['Falsa del equipo']['scope'], 'personal')
        self.assertNotIn('Falsa del equipo', lists(leader))

    def test_import_flac_and_stable_song_url(self):
        audio = io.BytesIO()
        with wave.open(audio, 'wb') as wav:
            wav.setparams((1, 2, 44100, 0, 'NONE', 'not compressed'))
            wav.writeframes(b'\0\0' * 4410)
        archive = TEMP_DIR / 'regression.zip'
        with zipfile.ZipFile(archive, 'w') as bundle:
            for name in ('Piano.wav', 'Click.wav', 'Guia.wav'):
                bundle.writestr(name, audio.getvalue())
        metadata, warnings = process_assembled_zip(str(archive), 'Regression song', 'Test', 120, 'E')
        self.assertEqual(len(metadata['stems']), 3, warnings)
        self.assertEqual([s['category'] for s in metadata['stems'][:2]], ['click', 'guide'])
        for stem in metadata['stems']:
            response = self.client.get(f"/songs/{metadata['id']}/{stem['filename']}")
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response.data[:4], b'fLaC')
            response.close()
        catalog = self.client.get('/api/songs', headers=self.login()).json
        self.assertTrue(any(song['id'] == metadata['id'] for song in catalog))

    def test_web_and_private_paths(self):
        for route in ('/', '/js/main.js', '/styles/base.css', '/vendor/jszip.min.js'):
            response = self.client.get(route)
            self.assertEqual(response.status_code, 200, route)
            response.close()
        self.assertEqual(self.client.get('/data/database/pulso.db').status_code, 404)

    def test_migration_idempotence_and_conflicts(self):
        with tempfile.TemporaryDirectory(dir=TEST_ROOT) as temporary:
            root = Path(temporary)
            source = root / 'www/songs/test/audio.flac'
            source.parent.mkdir(parents=True)
            source.write_bytes(b'original-audio')
            destination = root / 'data'
            first = migrate(root, destination)
            self.assertEqual(first, migrate(root, destination))
            self.assertTrue(source.exists())
            target = destination / 'songs/test/audio.flac'
            target.write_bytes(b'newer-audio')
            with self.assertRaises(RuntimeError):
                migrate(root, destination)
            self.assertEqual(target.read_bytes(), b'newer-audio')


def tearDownModule():
    WORKSPACE.cleanup()
