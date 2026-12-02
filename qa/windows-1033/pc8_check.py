"""Windows check of DRENOVAR 1033 pc8 against pc7, with each archive's own DRENOVAR.exe and its
autopilot, on GitHub's windows-2022 (no graphics card: the Microsoft Basic Render Driver draws on the
processor), against the TEST server drenovar-game-test (synthetic realm, QA mailbox; never production).

  skip      a clean first launch, rendered: «Skip intro» on the intro's loading screen (pc8:
            --autoplay-skip-at, frame times before and after the press; pc7: its own audit presses after
            up to 180 s); then a second clean launch of pc8 that waits for the intro (when it begins)
  exit      a clean first launch, --headless --verbose --quit-after 3000: GDScript resources and objects
            still in use at exit (pc7, pc8)
  accounts  pc8, headless: first → save (email code from the QA mailbox) → restart on install A;
            «Played before? Sign in» on three clean installs at different moments (fresh-login);
            first → later → restart on install C
  gpu       pc8, rendered: --autoplay=gpu (the measurement route runs on Direct3D 12 and puts the
            player's graphics level back); on this machine the numbers are the processor's, not a GPU's
"""
import hashlib, json, os, pathlib, subprocess, sys, time, urllib.request, zipfile

REQ = json.load(open('qa/windows-1033/pc8.json', encoding='utf-8'))
SCENARIO = sys.argv[1]
TEMP = pathlib.Path(os.environ['RUNNER_TEMP'])
OUT = TEMP / 'pc8' / SCENARIO
SERVER = REQ['server']
RUN_ID = os.environ.get('GITHUB_RUN_ID', str(int(time.time())))

def log(*parts):
    print(time.strftime('%H:%M:%S'), *parts, flush=True)

def install(tag):
    """The release's own archive, checked against its SHA256.txt, unpacked once per tag."""
    base = 'https://github.com/ali7prg/Drenovar/releases/download/%s/' % tag
    folder = TEMP / ('install-' + tag)
    if folder.exists():
        return next(folder.rglob('DRENOVAR.exe'))
    archive = TEMP / (tag + '.zip')
    urllib.request.urlretrieve(base + 'DRENOVAR-Windows-x64.zip', archive)
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    sums = urllib.request.urlopen(base + 'SHA256.txt', timeout=60).read().decode('utf-8', 'replace')
    log(tag, 'sha256', digest, 'listed' if digest in sums else 'NOT LISTED')
    if digest not in sums:
        raise SystemExit('the archive of %s does not match its SHA256.txt' % tag)
    zipfile.ZipFile(archive).extractall(folder)
    return next(folder.rglob('DRENOVAR.exe'))

def play(exe, name, appdata, args, headless=False, timeout=5400, route='accounts'):
    folder = OUT / name
    folder.mkdir(parents=True, exist_ok=True)
    appdata.mkdir(parents=True, exist_ok=True)
    env = {**os.environ, 'APPDATA': str(appdata), 'DRENOVAR_PC_WINDOW': 'keep', 'DRENOVAR_LANGUAGE': 'en'}
    cmd = [str(exe), '--log-file', str(folder / 'godot.log')] + (['--headless'] if headless else ['--resolution', '1600x900']) + \
          ['--', '--server=' + SERVER, '--autoplay-out=' + str(folder), '--autoplay-quit'] + args
    started = time.time()
    try:
        code = subprocess.run(cmd, env=env, timeout=timeout).returncode
    except subprocess.TimeoutExpired:
        code = 'timeout'
    report = {}
    path = folder / ('autoplay-%s.json' % route)
    if path.exists():
        report = json.loads(path.read_text('utf-8'))
    row = {'run': name, 'exit': code, 'seconds': round(time.time() - started, 1), 'passed': report.get('passed'),
           'checks': '%d/%d' % (sum(1 for c in report.get('checks', []) if c.get('ok')), len(report.get('checks', []))),
           'failures': report.get('failures')}
    for key in ('skip_timing', 'skip_to_save_window_ms', 'loading_frames', 'forest_loading_at_skip', 'intro_started_s',
                'intro_started', 'login_pressed_on', 'login_pressed_at_s', 'launch_seconds', 'all_frames', 'gpu_device', 'vault'):
        if key in report:
            row[key] = report[key]
    if 'long_frames' in report:
        long = report['long_frames']
        row['long_frames'] = {'count': len(long), 'max_ms': max([f['ms'] for f in long] or [0]),
                              'loading_screen': sum(1 for f in long if f.get('screen') == 'loading')}
    if 'gpu_rows' in report:
        row['gpu_rows'] = report['gpu_rows']
    log('RUN', json.dumps({k: v for k, v in row.items() if k not in ('gpu_rows', 'all_frames')}, ensure_ascii=False))
    return row

def exit_leaks(exe, name, appdata):
    folder = OUT / name
    folder.mkdir(parents=True, exist_ok=True)
    appdata.mkdir(parents=True, exist_ok=True)
    env = {**os.environ, 'APPDATA': str(appdata), 'DRENOVAR_PC_WINDOW': 'keep', 'DRENOVAR_LANGUAGE': 'en'}
    logfile = folder / 'godot.log'
    started = time.time()
    try:
        code = subprocess.run([str(exe), '--headless', '--verbose', '--quit-after', '3000', '--log-file', str(logfile),
                               '--', '--server=' + SERVER], env=env, timeout=3600).returncode
    except subprocess.TimeoutExpired:
        code = 'timeout'
    text = logfile.read_text('utf-8', 'replace') if logfile.exists() else ''
    in_use = [l.strip() for l in text.splitlines() if l.startswith('Resource still in use')]
    row = {'run': name, 'exit': code, 'seconds': round(time.time() - started, 1),
           'resources_still_in_use': len(in_use), 'scripts_still_in_use': [l for l in in_use if '.gd ' in l],
           'leaked_instances': sum(1 for l in text.splitlines() if l.startswith('Leaked instance')),
           'rid_leaks': sum(1 for l in text.splitlines() if 'RID allocations' in l),
           'summary_lines': [l.strip() for l in text.splitlines() if 'still in use at exit' in l or 'leaked at exit' in l]}
    log('EXIT', json.dumps(row, ensure_ascii=False))
    return row

def main():
    OUT.mkdir(parents=True, exist_ok=True)
    rows = []
    new, old = REQ['new'], REQ['old']
    if SCENARIO == 'skip':
        exe_new, exe_old = install(new), install(old)
        rows.append(play(exe_old, 'pc7-first-skip', TEMP / 'ad-skip-old', ['--autoplay=accounts', '--autoplay-step=first']))
        rows.append(play(exe_new, 'pc8-first-skip', TEMP / 'ad-skip-new', ['--autoplay=accounts', '--autoplay-step=first',
                                                                         '--autoplay-skip-at=%s' % REQ.get('skip_at', 20)]))
        rows.append(play(exe_new, 'pc8-first-intro', TEMP / 'ad-intro-new', ['--autoplay=accounts', '--autoplay-step=first']))
    elif SCENARIO == 'exit':
        rows.append(exit_leaks(install(old), 'pc7-exit', TEMP / 'ad-exit-old'))
        rows.append(exit_leaks(install(new), 'pc8-exit', TEMP / 'ad-exit-new'))
    elif SCENARIO == 'accounts':
        exe = install(new)
        email = 'qa-pc8-%s@example.com' % RUN_ID
        later = 'qa-pc8-later-%s@example.com' % RUN_ID
        common = ['--autoplay=accounts', '--autoplay-ids=' + str(OUT / 'ids.json'), '--autoplay-email=' + email,
                  '--autoplay-email2=qa-pc8-b-%s@example.com' % RUN_ID, '--autoplay-email3=qa-pc8-c-%s@example.com' % RUN_ID]
        a = TEMP / 'ad-A'
        rows.append(play(exe, 'A-first', a, common + ['--autoplay-step=first', '--autoplay-skip-at=3'], headless=True))
        rows.append(play(exe, 'A-save', a, common + ['--autoplay-step=save'], headless=True))
        rows.append(play(exe, 'A-restart', a, common + ['--autoplay-step=restart'], headless=True))
        for n, at in enumerate(REQ.get('login_at', [1, 6, 20])):
            rows.append(play(exe, 'B%d-fresh-login-at-%s' % (n, at), TEMP / ('ad-B%d' % n),
                             common + ['--autoplay-step=fresh-login', '--autoplay-login-at=%s' % at], headless=True))
        c = TEMP / 'ad-C'
        rest = ['--autoplay=accounts', '--autoplay-ids=' + str(OUT / 'ids-later.json'), '--autoplay-email=' + later]
        rows.append(play(exe, 'C-first', c, rest + ['--autoplay-step=first', '--autoplay-skip-at=3'], headless=True))
        rows.append(play(exe, 'C-later', c, rest + ['--autoplay-step=later'], headless=True))
        rows.append(play(exe, 'C-restart', c, rest + ['--autoplay-step=restart'], headless=True))
    elif SCENARIO == 'gpu':
        rows.append(play(install(new), 'pc8-gpu', TEMP / 'ad-gpu', ['--autoplay=gpu', '--autoplay-gpu-frames=2,2',
                         '--autoplay-gpu-views=' + REQ.get('gpu_views', 'city-70')], route='gpu', timeout=9000))
    (OUT / 'summary.json').write_text(json.dumps({'scenario': SCENARIO, 'new': new, 'old': old, 'server': SERVER, 'rows': rows},
                                                 indent=2, ensure_ascii=False), 'utf-8')
    ok = all(r.get('passed') is True for r in rows)
    if SCENARIO == 'exit':
        ok = rows[-1]['resources_still_in_use'] == 0
    raise SystemExit(0 if ok else 1)

if __name__ == '__main__':
    main()
