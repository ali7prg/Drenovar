"""QA only: real disposable inboxes (mail.tm) for the email-code sign-in test against a server that
sends real email. The inbox file is made by the tester and never committed or uploaded:
QA_MAILTM_INBOX=<inbox.json> for qa-hosted-forwarder.py: one inbox {address, password, token} or a list
of them (codes are then read from the inbox of the address asked for). create(n) makes new inboxes."""
import json, os, re, time, urllib.request, urllib.error

UA = {'User-Agent': 'DRENOVAR-QA/1033', 'Accept': 'application/json'}

def inboxes():
    data = json.load(open(os.environ['QA_MAILTM_INBOX']))
    return data if isinstance(data, list) else [data]

def inbox(address=None):
    found = inboxes()
    for entry in found:
        if address and entry['address'].lower() == address.lower():
            return entry
    return found[0]

def _call(method, path, body=None, token=None):
    h = dict(UA, **{'Content-Type': 'application/json'})
    if token:
        h['Authorization'] = 'Bearer ' + token
    for attempt in range(8):
        try:
            req = urllib.request.Request('https://api.mail.tm' + path, data=json.dumps(body).encode() if body is not None else None, headers=h, method=method)
            with urllib.request.urlopen(req, timeout=20) as r:
                return json.loads(r.read() or b'{}')
        except urllib.error.HTTPError as e:
            if e.code != 429 or attempt == 7:
                raise
            time.sleep(3.0 * (attempt + 1))

def create(count, prefix='drqa'):
    """New inboxes on an active mail.tm domain: [{address, password, token}]."""
    import secrets
    domains = _call('GET', '/domains')
    items = domains if isinstance(domains, list) else domains.get('hydra:member', [])
    domain = [d['domain'] for d in items if d.get('isActive')][0]
    made = []
    for _ in range(count):
        address = '%s%s@%s' % (prefix, secrets.token_hex(5), domain)
        password = secrets.token_urlsafe(18)
        _call('POST', '/accounts', {'address': address, 'password': password})
        made.append({'address': address, 'password': password, 'token': _call('POST', '/token', {'address': address, 'password': password})['token']})
    return made

def _get(path, address=None):
    h = dict(UA); h['Authorization'] = 'Bearer ' + inbox(address)['token']
    for attempt in range(8):
        try:
            with urllib.request.urlopen(urllib.request.Request('https://api.mail.tm' + path, headers=h), timeout=20) as r:
                return json.loads(r.read())
        except urllib.error.HTTPError as e:
            if e.code != 429 or attempt == 7:
                raise
            time.sleep(3.0 * (attempt + 1))

def messages(address=None):
    data = _get('/messages', address)
    return data if isinstance(data, list) else data.get('hydra:member', [])

def newest_after(seen_ids, wait=60.0, address=None):
    """The newest message (of the inbox of `address`) whose id is not in seen_ids, waiting up to
    `wait` seconds (or None)."""
    end = time.time() + wait
    while True:
        for m in messages(address):
            if m['id'] not in seen_ids:
                full = _get('/messages/' + m['id'], address)
                text = full.get('text') or ''
                code = (re.search(r'\b(\d{6})\b', text) or re.search(r'\b(\d{6})\b', full.get('subject', '')) or [None, ''])[1]
                return {'id': m['id'], 'from': (full.get('from') or {}).get('address', ''), 'subject': full.get('subject', ''),
                        'code': code, 'createdAt': full.get('createdAt', ''), 'text': text}
        if time.time() > end:
            return None
        time.sleep(4.0)
