"""Sesiones efímeras de redundancia A/B para reproductores del mismo usuario o grupo."""
import secrets
import time
from threading import Lock

from flask import Blueprint, jsonify, request
from backend.services.session import get_auth_user

app = Blueprint("redundancy", __name__)
rooms = {}
lock = Lock()

HEARTBEAT_CONNECTED_MS = 2500
FAILOVER_TIMEOUT_MS = 1500
ROOM_TTL_MS = 900_000


def clock_ms():
    return time.monotonic_ns() // 1_000_000


def _can_access_room(room, user):
    if room['owner'] == user['id']:
        return True
    if user.get('role') == 'admin' or room.get('owner_role') == 'admin':
        return True
    grupo_id = room.get('grupo_id')
    return bool(grupo_id and user.get('grupo_id') == grupo_id)


@app.route('/api/redundancy', methods=['POST'])
def rehearsal():
    user = get_auth_user()
    if not user:
        return jsonify(error='Inicia sesión en los dos equipos.'), 401
    data = request.get_json(silent=True)
    if not isinstance(data, dict):
        return jsonify(error='Mensaje inválido.'), 400
    action, raw_code, device, fingerprint = (data.get(k) for k in ('action', 'code', 'device', 'fingerprint'))
    if not isinstance(device, str) or not 8 <= len(device) <= 100 or not isinstance(raw_code, str):
        return jsonify(error='Identificación inválida.'), 400
    if not isinstance(fingerprint, str) or len(fingerprint) != 64:
        return jsonify(error='Huella inválida.'), 400

    code = raw_code.strip().lower()

    with lock:
        now = clock_ms()
        for expired in [key for key, room in rooms.items() if now - room['last'] > ROOM_TTL_MS]:
            del rooms[expired]

        if action == 'create':
            code = secrets.token_hex(3)
            rooms[code] = dict(
                owner=user['id'],
                owner_role=user.get('role'),
                grupo_id=user.get('grupo_id'),
                fingerprint=fingerprint,
                song_id=data.get('songId') if isinstance(data.get('songId'), str) else '',
                primary=device,
                backup=None,
                active_role='primary',
                auto_failover=True,
                playing=False,
                start=None,
                start_pos=0.0,
                jump=None,
                jump_seq=0,
                ack=False,
                epoch=1,
                last=now,
                primary_seen=now,
                backup_seen=0,
            )

        room = rooms.get(code)
        if not room or not _can_access_room(room, user):
            return jsonify(error='Sala no disponible para este equipo o grupo.'), 404

        if action == 'join' and not room['backup'] and device != room['primary']:
            if room['fingerprint'] != fingerprint:
                return jsonify(error='La canción o la configuración musical no coincide.'), 409
            room['backup'] = device
            room['backup_seen'] = now

        if device not in (room['primary'], room['backup']):
            return jsonify(error='La sala ya tiene dos equipos.'), 403

        primary = device == room['primary']
        if primary:
            room['primary_seen'] = now
        else:
            room['backup_seen'] = now

        # Auto-failover si ya inició reproducción y el equipo activo dejó de responder
        if room['backup'] and room['auto_failover'] and room['playing'] and room['start'] and now >= room['start'] + FAILOVER_TIMEOUT_MS:
            if room['active_role'] == 'primary' and not primary and (now - room['primary_seen'] >= FAILOVER_TIMEOUT_MS):
                room['active_role'] = 'backup'
                room['epoch'] += 1
            elif room['active_role'] == 'backup' and primary and (now - room['backup_seen'] >= FAILOVER_TIMEOUT_MS):
                room['active_role'] = 'primary'
                room['epoch'] += 1

        is_active = (primary and room['active_role'] == 'primary') or (not primary and room['active_role'] == 'backup')
        connected = bool(room['backup']) and (now - room['backup_seen'] < HEARTBEAT_CONNECTED_MS) and (now - room['primary_seen'] < HEARTBEAT_CONNECTED_MS)

        if action == 'song':
            if not is_active:
                return jsonify(error='Solo el equipo activo puede cambiar la canción.'), 409
            song_id = data.get('songId')
            if not isinstance(song_id, str) or not song_id:
                return jsonify(error='Canción inválida.'), 400
            room['fingerprint'] = fingerprint
            room['song_id'] = song_id
            room['playing'] = False
            room['start'] = None
            room['start_pos'] = 0.0
            room['jump'] = None
            room['ack'] = False
            room['epoch'] += 1
        elif room['fingerprint'] != fingerprint and action not in ('poll', 'takeover', 'config'):
            return jsonify(error='La canción o la configuración musical no coincide.'), 409

        if action == 'start':
            if not is_active or not connected or room['playing']:
                return jsonify(error='Necesitas un respaldo conectado y reproducción detenida.'), 409
            pos = data.get('position16ths', 0.0)
            room['start_pos'] = float(pos) if isinstance(pos, (int, float)) and pos >= 0 else 0.0
            room['start'] = now + 3000
            room['playing'] = True
            room['jump'] = None
            room['ack'] = False
            room['epoch'] += 1
        elif action == 'stop':
            if not is_active:
                return jsonify(error='Solo el equipo activo puede detener la sala.'), 409
            room['playing'] = False
            room['start'] = None
            room['jump'] = None
            room['ack'] = False
            room['epoch'] += 1
        elif action == 'jump':
            command = data.get('command')
            if (not is_active or not connected or not room['start'] or now < room['start']
                    or not isinstance(command, dict)):
                return jsonify(error='El salto requiere ambos equipos en reproducción.'), 409
            execute_at, tick_ms = command.get('executeAt'), data.get('tickMs')
            if (type(execute_at) is not int or not 0 < execute_at <= 100_000 or
                    type(tick_ms) not in (int, float) or not 80 <= tick_ms <= 260 or
                    not all(isinstance(command.get(k), str) and 0 < len(command[k]) <= 100 for k in ('songId', 'sectionId'))):
                return jsonify(error='Salto inválido.'), 400
            when = room['start'] + execute_at * tick_ms
            if not now + 1800 <= when <= now + 12000:
                return jsonify(error='El salto quedó fuera de la ventana de programación.'), 409
            room['jump_seq'] += 1
            room['ack'] = False
            room['jump'] = dict(
                sessionId=code,
                type='jump',
                seq=room['jump_seq'],
                executeAt=execute_at,
                songId=command['songId'],
                sectionId=command['sectionId'],
            )
        elif action == 'ack':
            if is_active or not room['jump'] or data.get('seq') != room['jump']['seq']:
                return jsonify(error='Confirmación inválida.'), 409
            room['ack'] = True
        elif action == 'takeover':
            if not room['backup']:
                return jsonify(error='No hay un segundo equipo conectado.'), 409
            target = data.get('target')
            if target in ('primary', 'backup'):
                room['active_role'] = target
            else:
                room['active_role'] = 'backup' if room['active_role'] == 'primary' else 'primary'
            room['epoch'] += 1
            is_active = (primary and room['active_role'] == 'primary') or (not primary and room['active_role'] == 'backup')
        elif action == 'config':
            if 'autoFailover' in data and isinstance(data['autoFailover'], bool):
                room['auto_failover'] = data['autoFailover']
        elif action not in ('create', 'join', 'poll', 'song'):
            return jsonify(error='Acción inválida.'), 400

        room['last'] = now
        peer_seen = room['backup_seen'] if primary else room['primary_seen']
        return jsonify(
            code=code,
            primary=primary,
            connected=connected,
            now=now,
            start=room['start'],
            startPos=room['start_pos'],
            playing=room['playing'],
            jump=room['jump'],
            ack=room['ack'],
            activeRole=room['active_role'],
            isAudioActive=is_active,
            autoFailover=room['auto_failover'],
            epoch=room['epoch'],
            songId=room['song_id'],
            fingerprint=room['fingerprint'],
            peerAgeMs=(now - peer_seen) if peer_seen else None,
        )
