import os
import json
from flask import request, jsonify
from backend.config import SETLISTS_FILE
from backend.services.auth import assign_song_to_group, get_all_groups_map
from flask import Blueprint
from backend.services.session import get_auth_user

app = Blueprint("setlists", __name__)

# ---------- Permisos de setlists por equipo ----------
#
# Cada setlist pertenece a un grupo (`group_id`) y tiene un alcance (`scope`):
#   - "team":     del equipo; todo el grupo la ve y descarga; solo el líder/sublíder (o el admin) la edita.
#   - "personal": de un usuario (`owner_id`); solo su dueño la ve y la edita (y el admin).
# Las setlists antiguas sin `scope` se consideran del equipo.
# `can_edit` se calcula al leer y nunca se guarda.

SCOPES = ('team', 'personal')
COMPUTED_FIELDS = ('can_edit',)


def is_admin(user):
    return bool(user) and user.get('role') == 'admin'


def is_team_manager(user):
    """Admin, líder o sublíder: pueden crear y editar setlists del equipo."""
    return is_admin(user) or (bool(user) and user.get('leadership_level') in ('leader', 'subleader'))


def setlist_scope(setlist):
    scope = setlist.get('scope')
    return scope if scope in SCOPES else 'team'


def can_view_setlist(user, setlist):
    if not user:
        return False
    if is_admin(user):
        return True
    if setlist.get('group_id') != user.get('grupo_id'):
        return False
    if setlist_scope(setlist) == 'team':
        return True
    return setlist.get('owner_id') == user.get('id')


def can_edit_setlist(user, setlist):
    if not can_view_setlist(user, setlist):
        return False
    if is_admin(user):
        return True
    if setlist_scope(setlist) == 'team':
        return is_team_manager(user)
    return setlist.get('owner_id') == user.get('id')


def _clean(setlist):
    """Copia sin campos calculados (no se guardan)."""
    return {k: v for k, v in setlist.items() if k not in COMPUTED_FIELDS}


def _content_signature(setlist):
    """Lo que un usuario puede querer cambiar (nombre, canciones y sus tonos), sin depender del formato
    exacto con que cada cliente (web o iOS) vuelve a serializar las canciones."""
    songs = setlist.get('songs') or []
    return (
        setlist.get('name'),
        tuple((s.get('id'), s.get('transposeKey')) for s in songs if isinstance(s, dict)),
    )


def _read_setlists():
    if not os.path.exists(SETLISTS_FILE):
        return []
    try:
        with open(SETLISTS_FILE, 'r', encoding='utf-8') as f:
            data = json.load(f)
        return data if isinstance(data, list) else []
    except Exception:
        return []


def _link_songs_to_group(group_id, setlist, user):
    """Las canciones de una setlist guardada quedan en el catálogo del grupo (cualquier rol puede aportar)."""
    if not group_id or group_id in ('default', 'admin'):
        return
    for s in (setlist.get('songs') or []):
        assign_song_to_group(
            group_id,
            song_id=s.get('folderId') or s.get('id'),
            title=s.get('title'),
            user_id=user.get('id')
        )


@app.route('/api/setlists', methods=['GET'])
def get_setlists():
    current_user = get_auth_user()
    # Invitado: nada
    if not current_user:
        return jsonify([]), 200

    try:
        data = _read_setlists()
        groups_map = get_all_groups_map()
        if not is_admin(current_user):
            user_group_id = current_user.get('grupo_id')
            if not user_group_id or user_group_id == 'default':
                return jsonify([]), 200

        visible = []
        for sl in data:
            if not can_view_setlist(current_user, sl):
                continue
            item = dict(sl)
            gid = item.get('group_id')
            if gid and not item.get('group_name') and gid in groups_map:
                item['group_name'] = groups_map[gid]
            item['scope'] = setlist_scope(sl)
            item['can_edit'] = can_edit_setlist(current_user, sl)
            visible.append(item)
        return jsonify(visible), 200
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route('/api/setlists', methods=['POST'])
def save_setlists():
    """Guarda las setlists que envía el cliente (todas las que ve el usuario), respetando permisos:
    - Las que el usuario puede editar se reemplazan, o se borran si ya no vienen.
    - Las que solo puede ver (p. ej. del equipo, siendo miembro) se conservan tal cual; sus cambios se
      ignoran y se informan en `skipped`.
    - Las que no ve (de otros grupos o personales de otros) nunca se tocan.
    - Las nuevas de un miembro son personales; las de un líder/sublíder, del equipo salvo que pida lo contrario.
    """
    try:
        data = request.json
        if data is None or not isinstance(data, list):
            return jsonify({"error": "Datos inválidos"}), 400
        current_user = get_auth_user()
        if not current_user:
            return jsonify({"error": "Debes iniciar sesión para guardar setlists."}), 401

        existing = _read_setlists()
        admin = is_admin(current_user)
        manager = is_team_manager(current_user)
        user_group_id = current_user.get('grupo_id')
        user_group_name = current_user.get('group_name')
        if not admin and (not user_group_id or user_group_id == 'default'):
            return jsonify({"error": "No perteneces a un grupo activo para guardar setlists."}), 400

        incoming = [sl for sl in data if isinstance(sl, dict)]
        incoming_by_id = {sl.get('id'): sl for sl in incoming if sl.get('id')}
        existing_ids = {sl.get('id') for sl in existing if sl.get('id')}
        skipped = []
        final_data = []

        # 1. Setlists existentes: conservar, reemplazar o borrar según permisos
        for old in existing:
            sid = old.get('id')
            if not can_edit_setlist(current_user, old):
                final_data.append(old)
                if can_view_setlist(current_user, old) and sid in incoming_by_id \
                        and _content_signature(incoming_by_id[sid]) != _content_signature(old):
                    skipped.append(old.get('name') or sid)
                continue
            if sid not in incoming_by_id:
                continue  # borrada por alguien con permiso
            new = _clean(incoming_by_id[sid])
            # Grupo, dueño y alcance los decide el servidor (los clientes pueden no enviarlos)
            new['group_id'] = old.get('group_id') if admin else user_group_id
            new['group_name'] = old.get('group_name') if admin else user_group_name
            if old.get('owner_id') is not None:
                new['owner_id'] = old.get('owner_id')
                new['owner_name'] = old.get('owner_name')
            requested = new.get('scope')
            new['scope'] = requested if (manager and requested in SCOPES) else setlist_scope(old)
            if new['scope'] == 'personal' and new.get('owner_id') is None:
                new['owner_id'] = current_user.get('id')
                new['owner_name'] = current_user.get('username')
            if admin and not new.get('group_id') and incoming_by_id[sid].get('group_id'):
                new['group_id'] = incoming_by_id[sid].get('group_id')
                new['group_name'] = incoming_by_id[sid].get('group_name')
            _link_songs_to_group(new.get('group_id'), new, current_user)
            final_data.append(new)

        # 2. Setlists nuevas
        visible_ids = {sl.get('id') for sl in existing if sl.get('id') and can_view_setlist(current_user, sl)}
        for sl in incoming:
            sid = sl.get('id')
            if sid and sid in visible_ids:
                continue  # ya tratada arriba
            new = _clean(sl)
            if sid and sid in existing_ids:
                # Coincide con una setlist que este usuario no ve (otro grupo): nunca pisarla
                new['id'] = f"{sid}-{current_user.get('id')}"
            if not admin:
                new['group_id'] = user_group_id
                new['group_name'] = user_group_name
            requested = new.get('scope')
            new['scope'] = requested if (manager and requested in SCOPES) else ('team' if manager else 'personal')
            new['owner_id'] = current_user.get('id')
            new['owner_name'] = current_user.get('username')
            _link_songs_to_group(new.get('group_id'), new, current_user)
            final_data.append(new)

        with open(SETLISTS_FILE, 'w', encoding='utf-8') as f:
            json.dump(final_data, f, indent=2, ensure_ascii=False)
        print("Setlists actualizadas en el servidor local.")
        response = {"status": "success", "message": "Setlists guardadas correctamente"}
        if skipped:
            response["skipped"] = skipped
            response["message"] = ("Setlists guardadas. Sin permiso para modificar: " + ", ".join(skipped))
        return jsonify(response), 200
    except Exception as e:
        print(f"Error guardando setlists: {e}")
        return jsonify({"error": str(e)}), 500
