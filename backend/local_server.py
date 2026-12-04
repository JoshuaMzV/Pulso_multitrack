"""Servidor de desarrollo: python -m backend.local_server."""
import os
import urllib.error
import urllib.request
from flask import Flask, Response, request
from backend.config import ensure_data_directories

def create_app():
    ensure_data_directories()
    from backend.routes import auth, songs, setlists, system, web, redundancy
    app = Flask(__name__, static_folder=None)
    proxy_target = os.environ.get('PULSO_PROXY_TARGET', '').rstrip('/')

    @app.after_request
    def add_cors_headers(response):
        response.headers['Access-Control-Allow-Origin'] = '*'
        response.headers['Access-Control-Allow-Headers'] = 'Authorization, Content-Type'
        response.headers['Access-Control-Allow-Methods'] = 'GET, POST, PUT, DELETE, OPTIONS'
        return response

    @app.before_request
    def handle_options_or_proxy():
        if request.method == 'OPTIONS':
            return ('', 204)
        if proxy_target and (
            request.path.startswith('/api/')
            or request.path.startswith('/songs/')
            or request.path == '/catalog.json'
        ):
            qs = request.query_string.decode('utf-8')
            target_url = f"{proxy_target}{request.path}" + (f"?{qs}" if qs else '')
            headers = {'User-Agent': request.headers.get('User-Agent', 'Mozilla/5.0')}
            for key in ('Authorization', 'Content-Type', 'Accept', 'Range'):
                val = request.headers.get(key)
                if val:
                    headers[key] = val
            body = request.get_data() if request.method in ('POST', 'PUT', 'PATCH', 'DELETE') else None
            req = urllib.request.Request(target_url, data=body, headers=headers, method=request.method)
            try:
                with urllib.request.urlopen(req, timeout=300) as resp:
                    content_type = resp.headers.get('Content-Type', 'application/octet-stream')
                    return Response(resp.read(), status=resp.status, content_type=content_type)
            except urllib.error.HTTPError as err:
                content_type = err.headers.get('Content-Type', 'application/json') if err.headers else 'application/json'
                return Response(err.read(), status=err.code, content_type=content_type)
            except Exception as err:
                return Response(f'{{"error":"Proxy error: {err}"}}', status=502, content_type='application/json')

    for module in (auth, songs, setlists, system, web, redundancy):
        app.register_blueprint(module.app)
    return app

app = create_app()

if __name__ == '__main__':
    app.run(host=os.environ.get('PULSO_HOST', '127.0.0.1'),
            port=int(os.environ.get('PULSO_PORT', '5000')), debug=False)
