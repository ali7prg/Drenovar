"""Test first launch without signing in. Adapted from qa/windows-1033/pc8_check.py.

The workflow blocks outbound access for each verified EXE before running measure.
Optional candidate fields for request.json:
  {"build":"1036","sha256":"<64 lower-case hex digits>","tag":"desktop-v0.6.0-b1036-pc1"}
  {"build":"1036","sha256":"<ZIP SHA-256>","run_id":123456,"artifact":"drenovar-pc-1036-pc1"}
Use the ZIP digest, not the artifact wrapper digest. Both inputs must be in this repository.
"""
import ctypes
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import time
import zipfile

ARCHIVE = 'DRENOVAR-Windows-x64.zip'
BASELINE = dict(tag='desktop-v0.6.0-b1035-pc1', build='1035',
                sha256='f63db9c6512ebf371e0f13a194c4044508f1cb245d83e8d7c1ff63e1ac979fe7')
TEMP = Path(os.environ['RUNNER_TEMP'])
EVIDENCE = TEMP / 'launch-evidence'
CASE = os.environ.get('TEST_CASE', 'paired')
TOUR = CASE == 'tour720'
QHD = CASE == 'intro1440'


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def inputs():
    request = json.loads(Path(__file__).with_name('request.json').read_text('utf-8'))
    if CASE == 'paired':
        yield 'baseline', BASELINE
    spec = request['candidate']
    if spec is not None:
        require(re.fullmatch('[0-9]{4,6}', spec['build']) and re.fullmatch('[0-9a-f]{64}', spec['sha256']),
                'Invalid candidate build or SHA-256.')
        if 'tag' in spec:
            require(re.fullmatch('[A-Za-z0-9][A-Za-z0-9._-]*', spec['tag']), 'Invalid release tag.')
        else:
            require(isinstance(spec['run_id'], int) and spec['run_id'] > 0 and
                    re.fullmatch('[A-Za-z0-9][A-Za-z0-9._-]*', spec['artifact']), 'Invalid artifact.')
        yield 'candidate', spec


def inspect_zip(path, spec, target):
    with path.open('rb') as f:
        h = hashlib.sha256()
        for block in iter(lambda: f.read(1024 * 1024), b''):
            h.update(block)
        digest = h.hexdigest()
    require(digest == spec['sha256'], 'Archive digest mismatch. No launch.')
    with zipfile.ZipFile(path) as z:
        require(sorted(z.namelist()) == ['DRENOVAR/DRENOVAR.exe', 'DRENOVAR/DRENOVAR.pck', 'DRENOVAR/README.txt'],
                'Unexpected files in release ZIP.')
        require(f"(build {spec['build']}) for Windows" in z.read('DRENOVAR/README.txt').decode('utf-8'),
                'Unexpected build in README.')
        z.extractall(target)  # Fixed file list above. Unpacking checks each CRC.
    print('Verified', spec['build'], digest, flush=True)


def prepare(name, spec):
    folder = TEMP / ('download-' + name)
    folder.mkdir()
    if 'tag' in spec:
        command = ['release', 'download', spec['tag'], '--pattern', ARCHIVE]
    else:
        command = ['run', 'download', str(spec['run_id']), '--name', spec['artifact']]
    subprocess.run(['gh', *command, '--repo', os.environ['GITHUB_REPOSITORY'], '--dir', str(folder)], check=True)
    found = list(folder.rglob(ARCHIVE))
    require(len(found) == 1, 'Expected exactly one Windows release ZIP.')
    inspect_zip(found[0], spec, TEMP / ('offline-' + name))


# Windows process counters in bytes and 100 ns units, independent of Python's bitness.
class Counters(ctypes.Structure):
    _fields_ = [('cb', ctypes.c_uint32), ('faults', ctypes.c_uint32)] + [
        (key, ctypes.c_size_t) for key in ('peak_rss', 'rss', 'peak_paged', 'paged', 'peak_unpaged',
                                          'unpaged', 'pagefile', 'peak_pagefile', 'private')]


def resize_window(pid, target):
    # The game clamps a saved window to the desktop at startup. Test a manual
    # resize as well, including a larger client area on a small CI desktop.
    from ctypes import wintypes as w
    api = ctypes.WinDLL('user32', use_last_error=True)
    handle = w.HWND
    rect_p = ctypes.POINTER(w.RECT)
    api.GetWindowThreadProcessId.argtypes = [handle, ctypes.POINTER(w.DWORD)]
    api.IsWindowVisible.argtypes = [handle]
    api.GetClientRect.argtypes = api.GetWindowRect.argtypes = [handle, rect_p]
    api.SetWindowPos.argtypes = [handle, handle, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, w.UINT]
    callback = ctypes.WINFUNCTYPE(w.BOOL, handle, w.LPARAM)

    @callback
    def visit(hwnd, _):
        owner, client, outer = w.DWORD(), w.RECT(), w.RECT()
        api.GetWindowThreadProcessId(hwnd, ctypes.byref(owner))
        if owner.value == pid and api.IsWindowVisible(hwnd) and api.GetClientRect(hwnd, ctypes.byref(client)):
            if client.right >= 1024 and client.bottom >= 600 and (client.right, client.bottom) != target:
                if api.GetWindowRect(hwnd, ctypes.byref(outer)):
                    width = target[0] + outer.right - outer.left - client.right
                    height = target[1] + outer.bottom - outer.top - client.bottom
                    # Asynchronous request. Never block the watchdog on a first shader compile.
                    api.SetWindowPos(hwnd, None, 0, 0, width, height, 0x4000 | 0x0010 | 0x0004)
        return True

    api.EnumWindows(visit, 0)


def monitor(proc):
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    handle = ctypes.c_void_p(int(proc._handle))
    start = time.monotonic()
    samples = []
    timed_out = False
    next_resize = 3.0
    while True:
        wall = time.monotonic() - start
        done = proc.poll() is not None
        if not done and wall >= next_resize and (TOUR or QHD):
            resize_window(proc.pid, (1280, 720) if TOUR else (2560, 1440))
            next_resize = wall + 5.0
        times = (ctypes.c_uint64 * 4)()
        io = (ctypes.c_uint64 * 6)()
        mem = Counters()
        mem.cb = ctypes.sizeof(mem)
        if (kernel.GetProcessTimes(handle, *(ctypes.byref(times, k * 8) for k in range(4))) and
                kernel.GetProcessIoCounters(handle, ctypes.byref(io)) and
                kernel.K32GetProcessMemoryInfo(handle, ctypes.byref(mem), mem.cb)):
            samples.append({'wall_s': round(wall, 3), 'cpu_s': round((times[2] + times[3]) / 1e7, 3),
                            'rss_mb': round(mem.rss / 2**20, 2), 'peak_rss_mb': round(mem.peak_rss / 2**20, 2),
                            'private_mb': round(mem.private / 2**20, 2), 'read_bytes': io[3], 'write_bytes': io[4]})
        if done:
            break
        if wall > 900:
            timed_out = True
            proc.kill()
            proc.wait(timeout=10)
            break
        try:
            proc.wait(timeout=0.5)
        except subprocess.TimeoutExpired:
            pass
    return {'exit_code': proc.returncode, 'timeout': timed_out, 'wall_s': round(wall, 3),
            'cpu_s': max((s['cpu_s'] for s in samples), default=0),
            'peak_rss_mb': max((s['peak_rss_mb'] for s in samples), default=0),
            'peak_private_mb': max((s['private_mb'] for s in samples), default=0)}, samples


def numbers(obj):
    return {k: v for k, v in obj.items() if isinstance(v, (int, float))}


def summarize(raw):
    checks = raw.get('checks', [])
    timing = raw.get('skip_timing', {})
    platform = raw.get('platform', {})
    return {
        'game_passed': raw.get('passed') is True and raw.get('finished') is True,
        'checks': len(checks),
        'failed_check_indexes': [i for i, row in enumerate(checks) if row.get('ok') is not True],
        'platform': {k: platform.get(k) for k in ('os', 'cpu', 'cpu_threads', 'memory_mb', 'gpu', 'gpu_type',
                                                  'renderer', 'driver', 'window', 'screen', 'vsync')},
        'launch_seconds': raw.get('launch_seconds'),
        'all_frames': numbers(raw.get('all_frames', {})),
        'settlement_first_seconds': numbers(raw.get('segments', {}).get('settlement_first_seconds', {})),
        'forest_loading_at_skip': raw.get('forest_loading_at_skip'),
        'loading_frames': numbers(raw.get('loading_frames', {})),
        'long_frames_ms': [f['ms'] for f in raw.get('long_frames', [])],
        'skip_to_save_window_ms': raw.get('skip_to_save_window_ms'),
        'skip_timing': numbers(timing),
        'window_frames_ms': timing.get('window_frames_ms', []),
    }


def capture(raw, dest):
    # Only known, pre-account, game-rendered screenshots. Never capture the desktop.
    shots = {}
    for label in ('settlement', 'first-launch-loading', 'intro', 'save-window', 'camera-home'):
        matches = list(raw.glob('[0-9][0-9]-' + label + '.png'))
        if len(matches) != 1:
            continue
        image = matches[0].read_bytes()
        if len(image) < 16384 or image[:8] != b'\x89PNG\r\n\x1a\n':
            continue
        width, height = struct.unpack('>II', image[16:24])
        if width < 800 or height < 450:
            continue
        shots[label] = {'width': width, 'height': height, 'sha256': hashlib.sha256(image).hexdigest()}
        (dest / (label + '.png')).write_bytes(image)
    return shots


def measure(name, spec, *, wait_for_story=False):
    root = TEMP / ('offline-' + name)
    exe = root / 'DRENOVAR' / 'DRENOVAR.exe'
    # Second independent launch on the same binary, leaving both profiles intact.
    if wait_for_story:
        require(name == 'candidate' and CASE == 'paired', 'Invalid story run.')
        root = root / 'story-profile'
        root.mkdir()
    raw = root / 'raw'
    dest = EVIDENCE / ('story' if wait_for_story else name)
    raw.mkdir()
    dest.mkdir(parents=True)
    # Pass only Windows' runtime environment. No repository credentials or runner variables.
    env = {k: v for k, v in os.environ.items() if k.upper() in {
        'SYSTEMROOT', 'WINDIR', 'PATH', 'PATHEXT', 'COMSPEC', 'SYSTEMDRIVE', 'PROGRAMFILES', 'PROGRAMFILES(X86)',
        'PROGRAMW6432', 'PROGRAMDATA', 'NUMBER_OF_PROCESSORS', 'PROCESSOR_ARCHITECTURE', 'PROCESSOR_IDENTIFIER'}}
    for key, folder in [('USERPROFILE', 'user'), ('APPDATA', 'user/AppData/Roaming'),
                        ('LOCALAPPDATA', 'user/AppData/Local'), ('TMP', 'temp'), ('TEMP', 'temp')]:
        (root / folder).mkdir(exist_ok=True, parents=True)
        env[key] = str(root / folder)
    env.update(DRENOVAR_PC_WINDOW='keep', DRENOVAR_LANGUAGE='en')
    # Hosted Windows Server has no WASAPI endpoint. Audio assets are tested separately.
    command = [str(exe), '--audio-driver', 'Dummy', '--log-file', str(raw / 'game.log'), '--resolution', '1600x900',
               '--', '--server=http://127.0.0.1:1', '--hosted', '--autoplay-out=' + str(raw), '--autoplay-quit',
               '--autoplay=accounts', '--autoplay-step=first', '--autoplay-skip-at=20']
    if wait_for_story:
        # Use the game's normal intro-start deadline. The paired measurements
        # above retain their original click during loading on both binaries.
        command.remove('--autoplay-skip-at=20')
    if TOUR or QHD:
        env['DRENOVAR_LANGUAGE'] = 'ru'
        del env['DRENOVAR_PC_WINDOW']
        profile = Path(env['APPDATA']) / 'Godot' / 'app_userdata' / 'DRENOVAR'
        profile.mkdir(parents=True, exist_ok=True)
        size = '1280, 720' if TOUR else '2560, 1440'
        (profile / 'pc_display.cfg').write_text('[window]\nfullscreen=false\nsize=Vector2i(' + size + ')\n', 'utf-8')
        resolution = '1280x720' if TOUR else '2560x1440'
        command[command.index('--resolution') + 1] = resolution
        command.insert(1, '--windowed')
    if TOUR:
        command = command[:command.index('--')] + ['--', '--server=http://127.0.0.1:1',
                  '--autoplay-out=' + str(raw), '--autoplay-quit', '--autoplay=tour']
    print('Clean launch', CASE, name, spec['build'], flush=True)
    with subprocess.Popen(command, cwd=exe.parent, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                          stdin=subprocess.DEVNULL) as proc:
        try:
            process, samples = monitor(proc)
        finally:
            if proc.poll() is None:
                proc.kill()
    try:
        report = json.loads((raw / ('autoplay-tour.json' if TOUR else 'autoplay-accounts.json')).read_text('utf-8'))
    except (OSError, ValueError):
        report = {}
    shots = capture(raw, dest)
    result = dict(build=spec['build'], sha256=spec['sha256'], process=process, screenshots=shots, **summarize(report))
    result['files'] = {}
    for payload in sorted(exe.parent.iterdir()):
        if payload.is_file() and payload.name in ('DRENOVAR.exe', 'DRENOVAR.pck', 'README.txt'):
            with payload.open('rb') as stream:
                result['files'][payload.name] = {'sha256': hashlib.file_digest(stream, 'sha256').hexdigest(),
                                                 'bytes': payload.stat().st_size}
    log = raw / 'game.log'
    text = log.read_text(encoding='utf-8', errors='replace') if log.exists() else ''
    result['script_errors'] = text.count('SCRIPT ERROR:')
    result['engine_errors'] = text.count('ERROR:')
    # First launch with a clean local profile. Keep the failure reason
    # while omitting anything that could carry a URL or account data.
    errors = [line for line in text.splitlines() if 'ERROR:' in line]
    result['error_lines'] = sorted({line[:240] for line in errors
                                    if not re.search(r'(?i)://(?!/)|@|token|secret|session|password|authorization|bearer|[a-z0-9_-]{48}', line)})[:20]
    print('First launch', result['platform'], 'engine errors', len(errors), result['error_lines'], flush=True)
    result['ok'] = bool(result['game_passed'] and not process['timeout'] and process['exit_code'] == 0
                        and report.get('build') == spec['build'] and report.get('accounts_step') == 'first'
                        and result['platform']['os'] == 'Windows' and result['all_frames'].get('frames', 0)
                        and len(samples) > 1 and process['peak_rss_mb'] and result['engine_errors'] == 0
                        and 'window_drawn_ms' in result['skip_timing']
                        and {'first-launch-loading', 'save-window'} <= shots.keys()
                        and shots['first-launch-loading']['sha256'] != shots['save-window']['sha256'])
    if wait_for_story:
        result['intro_started'] = report.get('intro_started')
        result['intro_started_s'] = report.get('intro_started_s')
        result['ok'] = bool(result['ok'] and result['intro_started'] is True and 'intro' in shots
                            and shots['intro']['sha256'] != shots['save-window']['sha256'])
    if TOUR:
        result['segments'] = {key: numbers(row) for key, row in report.get('segments', {}).items()
                              if key.startswith('camera_') and isinstance(row, dict)}
        result['ok'] = bool(result['game_passed'] and not process['timeout'] and process['exit_code'] == 0
                            and report.get('build') == spec['build'] and result['platform']['os'] == 'Windows'
                            and len(samples) > 1 and process['peak_rss_mb'] and result['engine_errors'] == 0
                            and {'camera_keys', 'camera_wheel', 'camera_drag', 'camera_fast'} <= result['segments'].keys()
                            and {'settlement', 'camera-home'} <= shots.keys())
    if TOUR or QHD:
        result['requested_size'] = resolution
        result['ok'] = result['ok'] and result['platform'].get('window') == ('(1280, 720)' if TOUR else '(2560, 1440)')
        result['ok'] = result['ok'] and all(f"{shot['width']}x{shot['height']}" == resolution for shot in shots.values())
    print('Checks', result['checks'], result['failed_check_indexes'], 'shots', list(shots), flush=True)
    (dest / 'samples.json').write_text(json.dumps(samples, indent=2), encoding='utf-8')
    (dest / 'summary.json').write_text(json.dumps(result, indent=2), encoding='utf-8')
    print(name, result['ok'], process, result['all_frames'], flush=True)
    return result['ok']


if __name__ == '__main__':
    require(sys.platform == 'win32' and os.getenv('GITHUB_ACTIONS') == 'true', 'Only for the Windows workflow.')
    mode = sys.argv[1]
    require(mode in ('prepare', 'measure'), 'Invalid mode.')
    jobs = list(inputs())
    if mode == 'prepare':
        for name, spec in jobs:
            prepare(name, spec)
    else:
        require('GH_TOKEN' not in os.environ and 'GITHUB_TOKEN' not in os.environ, 'No tokens during launch.')
        results = [measure(name, spec) for name, spec in jobs]
        if CASE == 'paired':
            for name, spec in jobs:
                if name == 'candidate':
                    results.append(measure(name, spec, wait_for_story=True))
        raise SystemExit(0 if all(results) else 1)
