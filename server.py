#!/usr/bin/env python3
"""Linux version of server.ps1: serves index.html and saves data to <data>/dashboard.json."""
import argparse, datetime, json, os, re, shutil, socket, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.path.dirname(os.path.abspath(__file__))
p = argparse.ArgumentParser()
p.add_argument('--port', type=int, default=8765)
p.add_argument('--data', default=os.path.join(ROOT, 'data'))
args = p.parse_args()

DATA = os.path.join(args.data, 'dashboard.json')
REV = os.path.join(args.data, 'rev.txt')
BACKUPS = os.path.join(args.data, 'backups')
os.makedirs(BACKUPS, exist_ok=True)
# Only answer to an IP address or a home-network name. Otherwise a malicious website could point its own
# domain at this server and read the tasks through your browser (DNS rebinding).
HOST_OK = re.compile(r'([\d.]+|[a-z0-9-]+(\.(local|lan|internal|home\.arpa))?)(:\d+)?', re.I)
CSP = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; font-src 'self'; connect-src 'self'; img-src 'self' data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
lock = threading.Lock()  # one save at a time, so the revision check can't race


def get_rev():
    try:
        with open(REV) as f: return int(f.read().strip() or 0)
    except FileNotFoundError: return 0


def read_data():
    try:
        with open(DATA, 'rb') as f: return f.read()
    except FileNotFoundError: return b'null'


def save_data(body):
    if os.path.exists(DATA):  # one backup per day, keep newest 30
        daily = os.path.join(BACKUPS, f'dashboard-{datetime.date.today()}.json')
        if not os.path.exists(daily): shutil.copy2(DATA, daily)
        for old in sorted(f for f in os.listdir(BACKUPS) if f.startswith('dashboard-'))[:-30]:
            os.remove(os.path.join(BACKUPS, old))
    tmp = DATA + '.tmp'
    with open(tmp, 'wb') as f: f.write(body); f.flush(); os.fsync(f.fileno())
    os.replace(tmp, DATA)  # atomic: a crash never leaves a half-written file
    rev = get_rev() + 1
    with open(REV, 'w') as f: f.write(str(rev))
    return rev


def lan_ip():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(('192.0.2.1', 9))  # no packet is sent; this just picks the outgoing interface
        return s.getsockname()[0]
    except OSError: return None
    finally: s.close()


class Handler(BaseHTTPRequestHandler):
    timeout = 10  # idle browser connections don't hold a thread forever

    def send(self, status, ctype, body, extra=None):
        self.send_response(status)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Security-Policy', CSP)
        self.send_header('X-Content-Type-Options', 'nosniff')
        for k, v in (extra or {}).items(): self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def host_ok(self):
        if HOST_OK.fullmatch(self.headers.get('Host') or ''): return True
        self.send(403, 'text/plain', b'Open the dashboard by its IP address')

    def do_GET(self):
        if not self.host_ok(): return
        path = self.path.split('?')[0]
        if path in ('/', '/index.html'):
            with open(os.path.join(ROOT, 'index.html'), 'rb') as f: return self.send(200, 'text/html; charset=utf-8', f.read())
        m = re.fullmatch(r'/assets/fonts/([a-z0-9-]+\.woff2)', path)
        if m and os.path.exists(os.path.join(ROOT, 'assets', 'fonts', m[1])):
            with open(os.path.join(ROOT, 'assets', 'fonts', m[1]), 'rb') as f: return self.send(200, 'font/woff2', f.read())
        if path == '/api/data':
            with lock: return self.send(200, 'application/json; charset=utf-8', read_data(), {'X-Rev': str(get_rev())})
        if path == '/api/info':
            ip = lan_ip()
            return self.send(200, 'application/json', json.dumps({'port': args.port, 'addresses': [ip] if ip else []}).encode())
        self.send(404, 'text/plain', b'Not found')

    def do_PUT(self):
        if not self.host_ok(): return
        if self.path.split('?')[0] != '/api/data': return self.send(404, 'text/plain', b'Not found')
        size = self.headers.get('Content-Length') or ''
        if not re.fullmatch(r'[0-9]{1,12}', size): return self.send(400, 'text/plain', b'Bad size')
        length = int(size)
        if length > 20 * 1024 * 1024: return self.send(413, 'text/plain', b'Too large')
        body = self.rfile.read(length)
        try:
            obj = json.loads(body, parse_constant=lambda c: json.loads(''))  # NaN isn't real JSON and would break the page
            if not isinstance(obj, dict) or not all(isinstance(obj.get(k), list) for k in ('tasks', 'areas', 'inbox')): raise ValueError
        except (ValueError, RecursionError):
            return self.send(400, 'text/plain', b'Not valid dashboard data')
        with lock:
            if self.headers.get('X-Rev') != str(get_rev()):  # another device saved first
                return self.send(409, 'application/json; charset=utf-8', read_data(), {'X-Rev': str(get_rev())})
            rev = save_data(body)
        self.send(200, 'text/plain', str(rev).encode(), {'X-Rev': str(rev)})

    def log_message(self, *a): pass  # keep the journal quiet


print(f'Dashboard running on port {args.port}', flush=True)
ThreadingHTTPServer(('0.0.0.0', args.port), Handler).serve_forever()
