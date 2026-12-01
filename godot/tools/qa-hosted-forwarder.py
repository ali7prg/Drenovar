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
    SERVED = {m['id'] for m in MAILTM.messages()}

class Forward(BaseHTTPRequestHandler):
    def real_mail(self):
        found = MAILTM.newest_after(SERVED, 12.0)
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
