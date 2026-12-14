"""macOS / Linux check of a published DRENOVAR PC archive (build 1034), with the archive's own
executable and its autopilot (src/pc/pc_autoplay.gd), against the TEST server (never production).

  first  a clean first launch: the intro, «Skip intro» at --autoplay-skip-at, the save window
  exit   --headless --verbose --quit-after 3000: exit code and what is still in use at exit
  gpu    --autoplay=gpu: GPU time of each graphics setting in the settlement; settings put back

Usage (CI or locally): python3 qa/pc-1034/unix_check.py <scenario>   (RUN_DIR or RUNNER_TEMP = work dir)
On Linux the rendered runs need a display (xvfb-run) and a Vulkan driver (Mesa).
"""
import hashlib
import json
import os
import pathlib
import platform
import shutil
import subprocess
import sys
import time
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
REQ = json.load(open(HERE / 'request.json', encoding='utf-8'))
SCENARIO = sys.argv[1]
TEMP = pathlib.Path(os.environ.get('RUN_DIR') or os.environ['RUNNER_TEMP'])
OUT = TEMP / 'pc1034' / SCENARIO
SERVER = REQ['server']
SYSTEM = platform.system()
ARCHIVE = {'Linux': 'DRENOVAR-Linux-x64.zip', 'Darwin': 'DRENOVAR-macOS-Universal.zip'}[SYSTEM]


def log(*parts):
    print(time.strftime('%H:%M:%S'), *parts, flush=True)


def executable(folder):
    if SYSTEM == 'Darwin':
        app = next(folder.rglob('DRENOVAR.app'))
        return next(p for p in (app / 'Contents' / 'MacOS').iterdir() if p.is_file())
    return next(folder.rglob('DRENOVAR.x86_64'))


def install(tag):
    """The release's own archive, checked against its SHA256.txt, unpacked once."""
    base = 'https://github.com/ali7prg/Drenovar/releases/download/%s/' % tag
    folder = TEMP / ('install-' + tag)
    if folder.exists():
        return executable(folder)
    archive = TEMP / (tag + '-' + ARCHIVE)
    urllib.request.urlretrieve(base + ARCHIVE, archive)
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    sums = urllib.request.urlopen(base + 'SHA256.txt', timeout=60).read().decode('utf-8', 'replace')
    log(tag, ARCHIVE, 'sha256', digest, 'listed' if digest in sums else 'NOT LISTED')
    if digest not in sums:
        raise SystemExit('the archive does not match its SHA256.txt')
    folder.mkdir(parents=True)
    # ditto (macOS) and unzip (Linux) keep the modes, symlinks and the app's signature.
    if SYSTEM == 'Darwin':
        subprocess.run(['ditto', '-x', '-k', str(archive), str(folder)], check=True)
    else:
        subprocess.run(['unzip', '-q', str(archive), '-d', str(folder)], check=True)
    exe = executable(folder)
    log('executable', exe)
    return exe


def environment(data):
    data.mkdir(parents=True, exist_ok=True)
    env = {**os.environ, 'DRENOVAR_PC_WINDOW': 'keep', 'DRENOVAR_LANGUAGE': 'en'}
    if SYSTEM == 'Linux':
        env['XDG_DATA_HOME'] = str(data)
    return env


def display(cmd, headless):
    if SYSTEM == 'Linux' and not headless and not os.environ.get('DISPLAY'):
        return ['xvfb-run', '-a', '-s', '-screen 0 1600x900x24'] + cmd
    return cmd


def play(exe, name, data, args, headless=False, timeout=5400, route='accounts'):
    folder = OUT / name
    folder.mkdir(parents=True, exist_ok=True)
    cmd = [str(exe), '--log-file', str(folder / 'godot.log')] + (['--headless'] if headless else ['--resolution', '1600x900']) + \
          ['--', '--server=' + SERVER, '--autoplay-out=' + str(folder), '--autoplay-quit'] + args
    started = time.time()
    try:
        code = subprocess.run(display(cmd, headless), env=environment(data), timeout=timeout).returncode
    except subprocess.TimeoutExpired:
        code = 'timeout'
    report = {}
    path = folder / ('autoplay-%s.json' % route)
    if path.exists():
        report = json.loads(path.read_text('utf-8'))
    row = {'run': name, 'system': SYSTEM, 'exit': code, 'seconds': round(time.time() - started, 1), 'passed': report.get('passed'),
           'checks': '%d/%d' % (sum(1 for c in report.get('checks', []) if c.get('ok')), len(report.get('checks', []))),
           'failures': report.get('failures')}
    for key in ('skip_timing', 'skip_to_save_window_ms', 'intro_started_s', 'intro_started', 'launch_seconds', 'gpu_device', 'vault'):
        if key in report:
            row[key] = report[key]
    if 'gpu_rows' in report:
        row['gpu_rows'] = report['gpu_rows']
    log('RUN', json.dumps({k: v for k, v in row.items() if k != 'gpu_rows'}, ensure_ascii=False))
    return row


def exit_leaks(exe, name, data):
    folder = OUT / name
    folder.mkdir(parents=True, exist_ok=True)
    logfile = folder / 'godot.log'
    started = time.time()
    try:
        code = subprocess.run([str(exe), '--headless', '--verbose', '--quit-after', '3000', '--log-file', str(logfile),
                               '--', '--server=' + SERVER], env=environment(data), timeout=3600).returncode
    except subprocess.TimeoutExpired:
        code = 'timeout'
    text = logfile.read_text('utf-8', 'replace') if logfile.exists() else ''
    in_use = [l.strip() for l in text.splitlines() if l.startswith('Resource still in use')]
    row = {'run': name, 'system': SYSTEM, 'exit': code, 'seconds': round(time.time() - started, 1),
           'resources_still_in_use': len(in_use), 'scripts_still_in_use': [l for l in in_use if '.gd ' in l],
           'leaked_instances': sum(1 for l in text.splitlines() if l.startswith('Leaked instance')),
           'script_errors': [l.strip() for l in text.splitlines() if 'SCRIPT ERROR' in l][:10]}
    log('EXIT', json.dumps(row, ensure_ascii=False))
    return row


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    if SCENARIO not in REQ.get('scenarios', []):
        log('scenario not requested this time')
        return
    exe = install(REQ['tag'])
    rows = []
    if SCENARIO == 'first':
        rows.append(play(exe, 'first-skip', TEMP / 'data-skip', ['--autoplay=accounts', '--autoplay-step=first',
                                                               '--autoplay-skip-at=%s' % REQ.get('skip_at', 20)]))
    elif SCENARIO == 'exit':
        rows.append(exit_leaks(exe, 'exit', TEMP / 'data-exit'))
    elif SCENARIO == 'gpu':
        rows.append(play(exe, 'gpu', TEMP / 'data-gpu', ['--autoplay=gpu', '--autoplay-gpu-frames=2,2',
                         '--autoplay-gpu-views=' + REQ.get('gpu_views', 'city-70')], route='gpu', timeout=9000))
    (OUT / 'summary.json').write_text(json.dumps({'scenario': SCENARIO, 'tag': REQ['tag'], 'server': SERVER, 'system': SYSTEM,
                                                 'rows': rows}, indent=2, ensure_ascii=False), 'utf-8')
    ok = all(r.get('passed') is True for r in rows)
    if SCENARIO == 'exit':
        ok = rows[-1]['exit'] == 0 and rows[-1]['resources_still_in_use'] == 0 and not rows[-1]['script_errors']
    raise SystemExit(0 if ok else 1)


if __name__ == '__main__':
    main()
