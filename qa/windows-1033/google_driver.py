"""QA of DRENOVAR 1033 pc4 on windows-2022: a real «Войти через Google» in the delivered DRENOVAR.exe
against the production server, with a person choosing the Google account on a phone.

The game runs on a clean Windows user folder with --server=<local forwarder> --hosted. The forwarder
(godot/tools/qa-hosted-forwarder.py) passes every request to the server, refuses guest creation and
email codes (QA_BLOCK_CREATE: a stray key press cannot create anything), and makes the game's Google
polls ask for the nonce of a link made here (QA_GOOGLE_NONCE_FILE). Only the link (the nonce's
SHA-256) leaves this machine; the nonce itself is never printed or uploaded.

  prepare  intro (the exe's own autopilot, step "first") → a normal launch on the choice window →
           keyboard: Down («Войти в существующий аккаунт»), Enter, Enter («Войти через Google») → the
           game waits for Google; writes link.txt and waiting.png
  finish   waits for the person's sign-in on the phone (restarting the game's 10-minute wait by
           keyboard when it ends), then checks that the game opened the expected profile: a screenshot,
           a clean close, and the exe's own autopilot step "restart" (the same game ID opens by itself
           from the DPAPI vault)
"""
import hashlib, json, os, pathlib, secrets, subprocess, sys, time, urllib.request, zipfile

REQ = json.load(open('qa/windows-1033/google.json', encoding='utf-8'))
TEMP = pathlib.Path(os.environ['RUNNER_TEMP'])
OUT = TEMP / 'google'
GAME = TEMP / 'install'
APPDATA = TEMP / 'appdata'
STATE = TEMP / 'google-state.json'
NONCE = TEMP / 'google-nonce.txt'
PORT = 8419
ENV = {**os.environ, 'APPDATA': str(APPDATA), 'DRENOVAR_PC_WINDOW': 'keep', 'DRENOVAR_LANGUAGE': 'ru'}
SERVER_ARGS = ['--server=http://127.0.0.1:%d' % PORT, '--hosted']

def log(*parts):
    print(time.strftime('%H:%M:%S'), *parts, flush=True)

def state(update=None):
    data = json.loads(STATE.read_text()) if STATE.exists() else {}
    if update:
        data.update(update)
        STATE.write_text(json.dumps(data, indent=2))
    return data

def ps(script, timeout=120):
    return subprocess.run(['powershell', '-NoProfile', '-Command', script], capture_output=True, text=True, timeout=timeout)

def screenshot(name):
    # The browser the game opened (nobody signs in on this machine) would cover the game's window.
    subprocess.run(['taskkill', '/IM', 'msedge.exe', '/F'], capture_output=True)
    time.sleep(20)
    path = OUT / name
    ps("Add-Type -AssemblyName System.Windows.Forms,System.Drawing; $b=[System.Windows.Forms.Screen]::PrimaryScreen.Bounds; "
       "$bmp=New-Object System.Drawing.Bitmap $b.Width,$b.Height; $g=[System.Drawing.Graphics]::FromImage($bmp); "
       "$g.CopyFromScreen($b.Location,[System.Drawing.Point]::Empty,$b.Size); $bmp.Save('%s')" % path)
    log('screenshot', name, path.exists())

def rows(name):
    path = OUT / name
    if not path.exists():
        return []
    out = []
    for line in path.read_text(encoding='utf-8', errors='replace').splitlines():
        try:
            out.append(json.loads(line))
        except ValueError:
            pass
    return out

def seen(path, method=None, since=0.0, name='forward.jsonl'):
    key = 'p'
    return [r for r in rows(name) if r.get(key) == path and (method is None or r.get('m') == method) and r.get('t', 0) >= since]

def alive(pid):
    return pid and str(pid) in ps('Get-Process -Id %d -ErrorAction SilentlyContinue | Select -Expand Id' % pid).stdout

def focus_and_keys(pid, keys, pause=25.0):
    """Brings the game's window to the front and types the keys one by one (a frame of the game on
    this GPU-less machine can take seconds: each key gets its own pause)."""
    from pywinauto import Application
    from pywinauto.keyboard import send_keys
    subprocess.run(['taskkill', '/IM', 'msedge.exe', '/F'], capture_output=True)   # the browser the game opened
    window = Application(backend='win32').connect(process=pid, timeout=30).top_window()
    for key in keys:
        window.set_focus()
        time.sleep(1.0)
        send_keys(key)
        log('key', key)
        time.sleep(pause)

def start_forwarder():
    env = {**os.environ, 'QA_GOOGLE_NONCE_FILE': str(NONCE), 'QA_BLOCK_CREATE': '1', 'QA_AUTH_LOG': str(OUT / 'auth.jsonl'),
           'QA_FORWARD_LOG': str(OUT / 'forward.jsonl')}
    flags = subprocess.DETACHED_PROCESS | subprocess.CREATE_NEW_PROCESS_GROUP
    proc = subprocess.Popen([sys.executable, 'godot/tools/qa-hosted-forwarder.py', REQ['server'], str(PORT)], env=env,
                            stdout=open(OUT / 'forwarder.log', 'a'), stderr=subprocess.STDOUT, creationflags=flags)
    for _ in range(30):
        try:
            urllib.request.urlopen('http://127.0.0.1:%d/api/auth/info' % PORT, timeout=10).read()
            log('forwarder up, pid', proc.pid)
            return proc.pid
        except Exception:
            time.sleep(1)
    raise SystemExit('the forwarder did not start')

def exe():
    return next(GAME.rglob('DRENOVAR.exe'))

def launch_game(tag):
    args = [str(exe()), '--log-file', str(OUT / ('godot-%s.log' % tag)), '--resolution', '1600x900', '--'] + SERVER_ARGS
    flags = subprocess.DETACHED_PROCESS | subprocess.CREATE_NEW_PROCESS_GROUP
    proc = subprocess.Popen(args, env=ENV, creationflags=flags)
    log('game launched', tag, 'pid', proc.pid)
    return proc.pid

def to_google_wait(pid, since):
    """Choice window → «Войти в существующий аккаунт» → «Войти через Google»; True once the game polls."""
    focus_and_keys(pid, ['{DOWN}', '{ENTER}', '{ENTER}'])
    deadline = time.time() + 900
    while time.time() < deadline:
        if seen('/api/auth/guest', since=since):
            log('a guest creation was asked (blocked): the focus was on «Продолжить»')
            return False
        if seen('/api/auth/google/finish', 'POST', since) or seen('/auth/google/start', 'GET', since):
            return True
        time.sleep(10)
    return False

def prepare():
    OUT.mkdir(parents=True, exist_ok=True)
    APPDATA.mkdir(exist_ok=True)
    zip_path = TEMP / 'game.zip'
    urllib.request.urlretrieve(REQ['archive']['url'], zip_path)
    digest = hashlib.sha256(zip_path.read_bytes()).hexdigest()
    log('archive', REQ['archive']['url'], digest)
    if digest != REQ['archive']['sha256']:
        raise SystemExit('unexpected SHA-256 of the archive')
    zipfile.ZipFile(zip_path).extractall(GAME)
    NONCE.write_text(secrets.token_hex(32))
    link = '%s/auth/google/start?n=%s&p=0&l=ru' % (REQ['server'], hashlib.sha256(NONCE.read_text().encode()).hexdigest())
    state({'archive_sha256': digest, 'forwarder': start_forwarder()})
    # The intro of a clean install, with the exe's own autopilot (it stops on the choice window).
    folder = OUT / 'first'
    folder.mkdir()
    r = subprocess.run([str(exe()), '--log-file', str(folder / 'godot.log'), '--resolution', '1600x900', '--'] + SERVER_ARGS +
                       ['--autoplay=accounts', '--autoplay-step=first', '--autoplay-out=' + str(folder), '--autoplay-quit'],
                       env=ENV, timeout=3000)
    report = json.loads((folder / 'autoplay-accounts.json').read_text('utf-8')) if (folder / 'autoplay-accounts.json').exists() else {}
    log('first launch: exit', r.returncode, 'passed', report.get('passed'), 'failures', report.get('failures'))
    for attempt in range(1, 4):
        since = time.time()
        pid = launch_game('wait-%d' % attempt)
        deadline = time.time() + 1200
        while time.time() < deadline and not seen('/api/auth/info', 'GET', since):
            time.sleep(10)
        log('choice window asked the server:', bool(seen('/api/auth/info', 'GET', since)))
        time.sleep(90)
        screenshot('choice-%d.png' % attempt)
        if to_google_wait(pid, since):
            time.sleep(30)
            screenshot('waiting.png')
            (OUT / 'link.txt').write_text(link + '\n')
            state({'game': pid, 'round_started': time.time(), 'rounds': 1, 'ready_at': time.strftime('%H:%M:%S UTC', time.gmtime())})
            log('READY: the game waits for Google')
            return
        screenshot('no-wait-%d.png' % attempt)
        subprocess.run(['taskkill', '/PID', str(pid), '/F'], capture_output=True)
        if seen('/api/auth/guest'):
            break
        time.sleep(20)
    raise SystemExit('the game did not reach the Google window')

def finish():
    st = state()
    pid = st['game']
    deadline = time.time() + REQ.get('wait_minutes', 200) * 60
    result = None
    while time.time() < deadline:
        answers = [r for r in rows('auth.jsonl') if r.get('p') == '/api/auth/google/finish' and r.get('s') != 202]
        if answers:
            result = answers[-1]
            break
        if not alive(pid):
            log('the game is gone'); break
        polls = seen('/api/auth/google/finish', 'POST', st['round_started'])
        last = max([r['t'] for r in polls], default=st['round_started'])
        if time.time() - st['round_started'] > 720 and time.time() - last > 300:
            # The game's own 10-minute wait ended: it is back on the choice window.
            since = time.time()
            log('the game\'s wait ended (round %d): again' % st['rounds'])
            screenshot('round-%d-ended.png' % st['rounds'])
            if not to_google_wait(pid, since):
                log('could not start another round'); break
            st = state({'round_started': time.time(), 'rounds': st['rounds'] + 1})
        time.sleep(15)
    summary = {'archive': REQ['archive']['url'], 'archive_sha256': st.get('archive_sha256'), 'server': REQ['server'],
               'expected_player': REQ['expected_player'], 'rounds': st.get('rounds'), 'answer': result}
    if result and result.get('signedIn'):
        log('signed in:', result.get('playerId'))
        time.sleep(480)   # the settlement loads (seconds per frame here)
        screenshot('signed-in.png')
        subprocess.run(['taskkill', '/PID', str(pid)], capture_output=True)   # WM_CLOSE: the game closes itself
        for _ in range(60):
            if not alive(pid): break
            time.sleep(5)
        if alive(pid):
            subprocess.run(['taskkill', '/PID', str(pid), '/F'], capture_output=True)
        (OUT / 'ids.json').write_text(json.dumps({'guest': REQ['expected_player']}))
        folder = OUT / 'restart'
        folder.mkdir()
        r = subprocess.run([str(exe()), '--log-file', str(folder / 'godot.log'), '--resolution', '1600x900', '--'] + SERVER_ARGS +
                           ['--autoplay=accounts', '--autoplay-step=restart', '--autoplay-ids=' + str(OUT / 'ids.json'),
                            '--autoplay-out=' + str(folder), '--autoplay-quit'], env=ENV, timeout=3000)
        report = json.loads((folder / 'autoplay-accounts.json').read_text('utf-8')) if (folder / 'autoplay-accounts.json').exists() else {}
        summary['restart'] = {'exit': r.returncode, 'passed': report.get('passed'), 'failures': report.get('failures'),
                              'checks': report.get('checks'), 'vault': report.get('vault')}
    else:
        screenshot('result.png')
    summary['created_anything'] = bool(seen('/api/auth/guest'))
    (OUT / 'summary.json').write_text(json.dumps(summary, indent=2, ensure_ascii=False), 'utf-8')
    log('SUMMARY', json.dumps(summary, ensure_ascii=False))
    ok = bool(result and result.get('signedIn') and result.get('playerId') == REQ['expected_player'] and summary.get('restart', {}).get('passed'))
    raise SystemExit(0 if ok else 1)

if __name__ == '__main__':
    {'prepare': prepare, 'finish': finish}[sys.argv[1]]()
