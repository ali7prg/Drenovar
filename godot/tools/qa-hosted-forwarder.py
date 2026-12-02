#!/usr/bin/env python3
"""QA only: forward http://127.0.0.1:PORT to a hosted DRENOVAR server (e.g. the
Cloudflare staging Worker) for a Godot client run in a container whose outbound
traffic must go through an HTTPS proxy (Godot's HTTPClient does not read
HTTPS_PROXY). Python's urllib does. Origin is rewritten to the target origin so the
server's same-origin check sees its own address. Nothing is logged but the status.

usage: qa-hosted-forwarder.py TARGET_URL [PORT]
"""
import os, sys, time, json, urllib.request, urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TARGET = sys.argv[1].rstrip('/')
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 8418
PASS = {'accept', 'accept-encoding', 'content-type', 'idempotency-key', 'x-drenovar-session',
        'x-drenovar-player', 'x-drenovar-staging-key', 'authorization', 'x-drenovar-economy', 'x-drenovar-client', 'x-drenovar-client-build',
        'if-none-match'}
# Answer headers the client reads (conditional polls, retries, timing).
BACK = ('etag', 'retry-after', 'server-timing', 'x-drenovar-quiet-until', 'x-drenovar-server-time', 'location')

class NoRedirect(urllib.request.HTTPRedirectHandler):
    # A redirect (the Google sign-in's way back to the game) goes to the client as it is.
    def redirect_request(self, *args, **kwargs):
        return None

OPENER = urllib.request.build_opener(NoRedirect)

# QA_MAILTM_INBOX=<inbox.json>: GET /api/qa/mail answers with the code of the newest real email in a
# mail.tm inbox not answered before (the server itself has no QA mailbox when it sends real email).
MAILTM = None
SERVED = set()
if os.environ.get('QA_MAILTM_INBOX'):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import qa_mailtm as MAILTM
    SERVED = {m['id'] for entry in MAILTM.inboxes() for m in MAILTM.messages(entry['address'])}

# QA_GOOGLE_NONCE_FILE=<file>: the game's polls for a Google sign-in (POST /api/auth/google/finish,
# purpose "login") ask for the nonce in that file instead of the game's own, so a person can choose the
# Google account on a phone through a link made from it beforehand (the link carries only its SHA-256).
GOOGLE_NONCE = open(os.environ['QA_GOOGLE_NONCE_FILE']).read().strip() if os.environ.get('QA_GOOGLE_NONCE_FILE') else ''
# QA_BLOCK_CREATE=1: refuse the calls that would create a guest settlement or send email, so a stray key
# press in a driven window cannot create anything on the server.
BLOCK = {'/api/auth/guest', '/api/auth/email/send', '/api/auth/email/verify', '/api/auth/switch'} if os.environ.get('QA_BLOCK_CREATE') else set()
# QA_AUTH_LOG=<file>: one line per sign-in call with the server's answer (status, code, signedIn, linked,
# game ID); never keys, nonces or email addresses.
def auth_line(method, path, status, data):
    if not os.environ.get('QA_AUTH_LOG') or not (path.startswith('/api/auth/') or path.startswith('/auth/google/')):
        return
    try:
        if data[:2] == b'\x1f\x8b':
            import gzip
            data = gzip.decompress(data)
        body = json.loads(data) if data[:1] in (b'{', b'[') else {}
    except Exception:
        body = {}
    profile = body.get('profile') if isinstance(body, dict) and isinstance(body.get('profile'), dict) else {}
    row = {'t': round(time.time(), 1), 'm': method, 'p': path, 's': status, 'code': body.get('code') if isinstance(body, dict) else None,
           'signedIn': body.get('signedIn') if isinstance(body, dict) else None, 'linked': body.get('linked') if isinstance(body, dict) else None,
           'pending': body.get('pending') if isinstance(body, dict) else None, 'playerId': profile.get('playerId') or (body.get('playerId') if isinstance(body, dict) else None)}
    with open(os.environ['QA_AUTH_LOG'], 'a') as log:
        log.write(json.dumps(row) + '\n')

class Forward(BaseHTTPRequestHandler):
    def real_mail(self):
        from urllib.parse import urlparse, parse_qs
        address = (parse_qs(urlparse(self.path).query).get('email') or [''])[0]
        found = MAILTM.newest_after(SERVED, 12.0, address or None)
        if found:
            SERVED.add(found['id'])
            sys.stderr.write('qa mail: %s from %s after the request\n' % (found['subject'].split(':')[0], found['from'].split('@')[-1]))
        data = json.dumps({'code': found['code'], 'subject': 'real email', 'from': found['from'].split('@')[-1], 'createdAt': found['createdAt']}
            if found else {'error': 'no new email yet'}).encode()
        self.send_response(200 if found else 404)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def handle_one(self, method):
        if MAILTM and method == 'GET' and self.path.startswith('/api/qa/mail'):
            return self.real_mail()
        started = time.time()
        length = int(self.headers.get('content-length') or 0)
        body = self.rfile.read(length) if length else None
        path_only = self.path.split('?')[0]
        if path_only in BLOCK:
            data = json.dumps({'error': 'QA forwarder: this call is blocked in this test', 'code': 'QA_BLOCKED'}).encode()
            self.send_response(403)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            auth_line(method, path_only, 403, data)
            return
        if GOOGLE_NONCE and method == 'POST' and path_only == '/api/auth/google/finish' and body:
            try:
                ask = json.loads(body)
                if ask.get('purpose') == 'login':
                    ask['nonce'] = GOOGLE_NONCE
                    body = json.dumps(ask).encode()
            except Exception:
                pass
        headers = {k: v for k, v in self.headers.items() if k.lower() in PASS}
        headers['User-Agent'] = 'drenovar-godot-qa/1.0'
        if self.headers.get('origin'):
            headers['Origin'] = TARGET
        req = urllib.request.Request(TARGET + self.path, data=body, method=method, headers=headers)
        try:
            with OPENER.open(req, timeout=30) as r:
                status, data, ctype, enc, extra = r.status, r.read(), r.headers.get('content-type'), r.headers.get('content-encoding'), r.headers
        except urllib.error.HTTPError as e:
            status, data, ctype, enc, extra = e.code, e.read(), e.headers.get('content-type'), e.headers.get('content-encoding'), e.headers
        self.send_response(status)
        for name in BACK:
            if extra.get(name): self.send_header(name, extra.get(name))
        if ctype: self.send_header('Content-Type', ctype)
        if enc: self.send_header('Content-Encoding', enc)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)
        auth_line(method, path_only, status, data)
        # QA_FORWARD_LOG=<file>: one line per request (time, method, path without query, status, ms,
        # the server's own timing) to see the order and the duplicates of what a client asks.
        if os.environ.get('QA_FORWARD_LOG'):
            with open(os.environ['QA_FORWARD_LOG'], 'a') as log:
                log.write(json.dumps({'t': round(started, 3), 'm': method, 'p': self.path.split('?')[0], 's': status,
                    'ms': round((time.time() - started) * 1000), 'kind': (json.loads(body or b'{}').get('kind') if body and self.path.endswith('command') else None),
                    'st': extra.get('server-timing')}) + '\n')
    def do_GET(self): self.handle_one('GET')
    def do_POST(self): self.handle_one('POST')
    def log_message(self, fmt, *args):
        sys.stderr.write('%s %s\n' % (self.command, args[1] if len(args) > 1 else ''))

ThreadingHTTPServer(('127.0.0.1', PORT), Forward).serve_forever()
