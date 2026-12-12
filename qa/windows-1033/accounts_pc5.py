"""QA of the email-code accounts of DRENOVAR 1033 pc5 on GitHub's windows-2022, with the archive's own
DRENOVAR.exe and its autopilot (--autoplay=accounts, godot/project/src/pc/pc_accounts_audit.gd).

  ru / en   against the PRODUCTION server with REAL email: three disposable inboxes (mail.tm) are made
            here; the local forwarder (godot/tools/qa-hosted-forwarder.py) passes every request to the
            server and answers the autopilot's /api/qa/mail from those inboxes. Each install is its own
            Windows user folder (APPDATA). Only test settlements are created (never the owner's).
  upgrade   an install of 1032 pc5 signed in with the test realm's 1032 key, then the pc5 archive
            unpacked over it, against the TEST server.

The inboxes' passwords and tokens stay in RUNNER_TEMP (never printed or uploaded); the server's
mail secrets never reach this machine.
"""
import hashlib, json, os, pathlib, subprocess, sys, time, urllib.request, zipfile

REQ = json.load(open('qa/windows-1033/accounts-pc5.json', encoding='utf-8'))
SCENARIO = sys.argv[1]
TEMP = pathlib.Path(os.environ['RUNNER_TEMP'])
OUT = TEMP / 'accounts' / SCENARIO
GAME = TEMP / 'install'
PORT = 8419

def log(*parts):
    print(time.strftime('%H:%M:%S'), *parts, flush=True)

def fetch(url, sha, name):
    path = TEMP / name
    urllib.request.urlretrieve(url, path)
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    log(name, url, digest)
    if sha and digest != sha:
        raise SystemExit('unexpected SHA-256 of ' + name)
    return path, digest

def start_forwarder(inboxes):
    env = {**os.environ, 'QA_MAILTM_INBOX': str(inboxes), 'QA_AUTH_LOG': str(OUT / 'auth.jsonl'), 'QA_FORWARD_LOG': str(OUT / 'forward.jsonl')}
    flags = subprocess.DETACHED_PROCESS | subprocess.CREATE_NEW_PROCESS_GROUP
    subprocess.Popen([sys.executable, 'godot/tools/qa-hosted-forwarder.py', REQ['server'], str(PORT)], env=env,
                     stdout=open(OUT / 'forwarder.log', 'a'), stderr=subprocess.STDOUT, creationflags=flags)
    for _ in range(60):
        try:
            urllib.request.urlopen('http://127.0.0.1:%d/api/auth/info' % PORT, timeout=10).read()
            return
        except Exception:
            time.sleep(1)
    raise SystemExit('the forwarder did not start')

def enable_dumps():
    """Windows Error Reporting keeps a minidump of a crashed DRENOVAR.exe (the faulting module and
    address); the game's own crash report goes to each step's console.txt."""
    dumps = OUT / 'dumps'
    dumps.mkdir(exist_ok=True)
    key = r'HKLM\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\DRENOVAR.exe'
    for name, kind, value in [('DumpFolder', 'REG_EXPAND_SZ', str(dumps)), ('DumpType', 'REG_DWORD', '1'), ('DumpCount', 'REG_DWORD', '10')]:
        r = subprocess.run(['reg', 'add', key, '/v', name, '/t', kind, '/d', value, '/f'], capture_output=True, text=True)
        log('LocalDumps', name, r.returncode, r.stdout.strip()[:80], r.stderr.strip()[:80])

def main():
    OUT.mkdir(parents=True)
    if SCENARIO not in REQ.get('scenarios', ['ru', 'en', 'upgrade']):
        log('scenario not requested this time')
        (OUT / 'summary.json').write_text(json.dumps({'scenario': SCENARIO, 'skipped': True}))
        return
    enable_dumps()
    rows = []
    language = 'en' if SCENARIO == 'en' else 'ru'
    archive, digest = fetch(REQ['archive']['url'], REQ['archive'].get('sha256', ''), 'new.zip')
    emails = []
    if SCENARIO == 'upgrade':
        old_zip, _ = fetch(REQ['old']['url'], REQ['old'].get('sha256', ''), 'old.zip')
        zipfile.ZipFile(old_zip).extractall(GAME)
        editor_zip = TEMP / 'editor.zip'
        urllib.request.urlretrieve('https://github.com/godotengine/godot/releases/download/4.6.3-stable/Godot_v4.6.3-stable_win64.exe.zip', editor_zip)
        zipfile.ZipFile(editor_zip).extractall(TEMP / 'editor')
        editor = next((TEMP / 'editor').rglob('Godot_v4.6.3-stable_win64.exe'))
        secret = TEMP / 'oldpc.secret'
        secret.write_text(hashlib.sha256(b'drenovar-qa-oldpc-1033-test-realm').hexdigest())
        appdata = TEMP / 'appdata-U'
        appdata.mkdir()
        env = {**os.environ, 'APPDATA': str(appdata), 'DRENOVAR_PC_WINDOW': 'keep', 'DRENOVAR_LANGUAGE': language}
        r = subprocess.run([str(editor), '--headless', '--main-pack', str(next(GAME.rglob('DRENOVAR.pck'))), '-s',
                            str(pathlib.Path('godot/project/qa_write_session_1032.gd').resolve()), '--', '--secret-file=' + str(secret)],
                           env=env, timeout=900, capture_output=True, text=True)
        log('1032 session written:', r.stdout.strip()[-200:])
        zipfile.ZipFile(archive).extractall(GAME)   # the update: pc5 over the 1032 folder
        plan = [['U', 'upgrade']]
        server_args = ['--server=' + REQ['test_server']]
    else:
        zipfile.ZipFile(archive).extractall(GAME)
        sys.path.insert(0, str(pathlib.Path('godot/tools').resolve()))
        os.environ['QA_MAILTM_INBOX'] = os.devnull
        import qa_mailtm
        made = qa_mailtm.create(3, 'drnv' + language)
        inboxes = TEMP / 'inboxes.json'   # stays here: passwords and tokens are not uploaded
        inboxes.write_text(json.dumps(made))
        emails = [m['address'] for m in made]
        log('inboxes', emails)
        start_forwarder(inboxes)
        plan = REQ['plans'][SCENARIO]
        server_args = ['--server=http://127.0.0.1:%d' % PORT, '--hosted']
    exe = next(GAME.rglob('DRENOVAR.exe'))
    email_args = ['--autoplay-email=' + emails[0], '--autoplay-email2=' + emails[1], '--autoplay-email3=' + emails[2]] if emails else []
    for install, step in plan:
        appdata = TEMP / ('appdata-' + install)
        appdata.mkdir(exist_ok=True)
        env = {**os.environ, 'APPDATA': str(appdata), 'DRENOVAR_PC_WINDOW': 'keep', 'DRENOVAR_LANGUAGE': language}
        folder = OUT / ('%s-%s' % (install, step))
        folder.mkdir()
        args = [str(exe), '--log-file', str(folder / 'godot.log'), '--resolution', '1600x900', '--'] + server_args + \
               ['--autoplay=accounts', '--autoplay-step=' + step, '--autoplay-ids=' + str(OUT / 'ids.json'),
                '--autoplay-out=' + str(folder), '--autoplay-quit'] + email_args
        started = time.time()
        try:
            with open(folder / 'console.txt', 'w', encoding='utf-8', errors='replace') as console:
                code = subprocess.run(args, env=env, timeout=3600, stdout=console, stderr=subprocess.STDOUT).returncode
        except subprocess.TimeoutExpired:
            code = 'timeout'
        if code not in (0, 3, 'timeout'):
            tail = (folder / 'console.txt').read_text('utf-8', errors='replace')[-3000:]
            log('CRASH console tail:', tail)
        report = {}
        path = folder / 'autoplay-accounts.json'
        if path.exists():
            report = json.loads(path.read_text('utf-8'))
        rows.append({'install': install, 'step': step, 'exit': code, 'seconds': round(time.time() - started, 1),
                     'passed': report.get('passed'), 'checks': len(report.get('checks', [])), 'failures': report.get('failures'),
                     'vault': report.get('vault'), 'language': report.get('language')})
        log('STEP', json.dumps(rows[-1], ensure_ascii=False))
    summary = {'scenario': SCENARIO, 'archive': REQ['archive']['url'], 'archive_sha256': digest,
               'server': REQ['test_server'] if SCENARIO == 'upgrade' else REQ['server'], 'steps': rows}
    ids = OUT / 'ids.json'
    if ids.exists():
        summary['ids'] = json.loads(ids.read_text('utf-8'))
    (OUT / 'summary.json').write_text(json.dumps(summary, indent=2, ensure_ascii=False), 'utf-8')
    raise SystemExit(0 if rows and all(r['passed'] for r in rows) else 1)

if __name__ == '__main__':
    main()
