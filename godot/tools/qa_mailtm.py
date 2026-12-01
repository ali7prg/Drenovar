"""QA only: a real disposable inbox (mail.tm) for the email-code sign-in test against a server that
sends real email. The inbox file (address, password, token) is made by the tester and never committed:
QA_MAILTM_INBOX=<inbox.json> for qa-hosted-forwarder.py."""
import json, os, re, time, urllib.request, urllib.error

UA = {'User-Agent': 'DRENOVAR-QA/1033', 'Accept': 'application/json'}

def inbox():
    return json.load(open(os.environ['QA_MAILTM_INBOX']))

def _get(path):
    h = dict(UA); h['Authorization'] = 'Bearer ' + inbox()['token']
    for attempt in range(8):
        try:
            with urllib.request.urlopen(urllib.request.Request('https://api.mail.tm' + path, headers=h), timeout=20) as r:
                return json.loads(r.read())
        except urllib.error.HTTPError as e:
            if e.code != 429 or attempt == 7:
                raise
            time.sleep(3.0 * (attempt + 1))

def messages():
    data = _get('/messages')
    return data if isinstance(data, list) else data.get('hydra:member', [])

def newest_after(seen_ids, wait=60.0):
    """The newest message whose id is not in seen_ids, waiting up to `wait` seconds (or None)."""
    end = time.time() + wait
    while True:
        for m in messages():
            if m['id'] not in seen_ids:
                full = _get('/messages/' + m['id'])
                text = full.get('text') or ''
                code = (re.search(r'\b(\d{6})\b', text) or re.search(r'\b(\d{6})\b', full.get('subject', '')) or [None, ''])[1]
                return {'id': m['id'], 'from': (full.get('from') or {}).get('address', ''), 'subject': full.get('subject', ''),
                        'code': code, 'createdAt': full.get('createdAt', ''), 'text': text}
        if time.time() > end:
            return None
        time.sleep(4.0)
