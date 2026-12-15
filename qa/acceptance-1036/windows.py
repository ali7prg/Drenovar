"""Run only the shipped first-launch flow on a clean Windows runner. No sign-in or game writes."""
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import threading
import time
import zipfile

build, size, lang = sys.argv[1:]
temp = Path(os.environ['RUNNER_TEMP'])
root = temp / 'standalone'
dest = root / 'reports'
dest.mkdir(parents=True)
profiles = temp / 'empty'
profiles.mkdir()
zip_name = 'DRENOVAR-Windows-x64.zip'
if build != '1036' or lang not in ('en', 'ru') or size not in ('1280x720', '1920x1080'):
    raise ValueError('Unknown acceptance target')
expected_zip = os.environ['EXPECTED_ZIP_SHA256']
expected_pck = os.environ['EXPECTED_PCK_SHA256']
if not all(re.fullmatch('[a-f0-9]{64}', h) for h in (expected_zip, expected_pck)):
    raise ValueError('Missing export checksums')
path = temp/'artifact'/zip_name

def digest(file):
    h = hashlib.sha256()
    with open(file,'rb') as f:
        for chunk in iter(lambda: f.read(1048576), b''):
            h.update(chunk)
    return h.hexdigest()

sha = digest(path)
print('WINDOWS_ZIP', build, sha, flush=True)
if sha != expected_zip:
    raise ValueError('Archive changed')
with zipfile.ZipFile(path) as archive:
    files = archive.namelist()
    required = {'DRENOVAR/DRENOVAR.exe', 'DRENOVAR/DRENOVAR.pck', 'DRENOVAR/README.txt','DRENOVAR/Gravedigger.cmd'}
    assert archive.read('DRENOVAR/Gravedigger.cmd') == b'@echo off\r\n"%~dp0DRENOVAR.exe" -- --gravedigger-replay\r\n'
    extras = set(files) - required
    if not required <= set(files) or len(set(files)) != len(files) or any(
            not re.fullmatch(r'DRENOVAR/[A-Za-z0-9_.-]+[.]dll', f, re.I) for f in extras):
        raise ValueError('Missing or unexpected Windows files')
    if ('commit ' + os.environ['GITHUB_SHA']) not in archive.read('DRENOVAR/README.txt').decode():
        raise ValueError('Archive comes from another revision')
    if archive.testzip() is not None:
        raise ValueError('Corrupted ZIP')
    archive.extractall(root/'app')
exe = root/'app'/'DRENOVAR'/'DRENOVAR.exe'
pck = exe.with_suffix('.pck')
pack = digest(pck)
print('WINDOWS_PCK',pack,flush=True)
if pack != expected_pck:
    raise ValueError('PCK changed after export')
# --hosted keeps the real accounts screen. Both endpoints point to our loopback listener.
# This route stops before the first account or guest command. Never use an owner profile.
env = {**os.environ, 'APPDATA':str(profiles), 'DRENOVAR_PC_WINDOW':'keep','DRENOVAR_LANGUAGE':lang}
# The archived project defaults to fullscreen (1024x768 on a hosted runner).
# Override only the display settings in this disposable test directory.
# The SHA-verified EXE and PCK are untouched. Assert screenshot dimensions.
width,height=map(int,size.split('x'))
# A hosted virtual desktop can be 1024x768. Windows clamps framed windows
# there, even with --resolution. Select a supported larger virtual desktop
# for this disposable CI session only. No registry writes or game changes.
import ctypes as win
from ctypes import wintypes
user=win.windll.user32
user.SetProcessDPIAware()
class Mode(win.Structure):
    _fields_ = [('device',wintypes.WCHAR*32), ('spec',wintypes.WORD),
                ('driver',wintypes.WORD), ('size',wintypes.WORD), ('extra',wintypes.WORD),
                ('fields',wintypes.DWORD), ('union',win.c_byte*16), ('other',win.c_short*5),
                ('form',wintypes.WCHAR*32), ('dpi',wintypes.WORD),
                ('bpp',wintypes.DWORD), ('width',wintypes.DWORD), ('height',wintypes.DWORD),
                ('flags',wintypes.DWORD), ('frequency',wintypes.DWORD), ('suffix',wintypes.DWORD*8)]
assert win.sizeof(Mode)==220
def desktop():
    return (user.GetSystemMetrics(0),user.GetSystemMetrics(1))
def select_display():
    modes=[]
    for idx in range(512):
        m=Mode()
        m.size=win.sizeof(Mode)
        if not user.EnumDisplaySettingsW(None,idx,win.byref(m)):
            break
        if m.bpp==32:
            modes.append(m)
    print('VIRTUAL_MODES',desktop(), sorted(set((m.width,m.height) for m in modes))[:45],flush=True)
    for m in sorted(modes,key=lambda m:(m.width*m.height,m.frequency)):
        if m.width<width or m.height<height:
            continue
        test=user.ChangeDisplaySettingsW(win.byref(m),2) # CDS_TEST
        if test==0 and user.ChangeDisplaySettingsW(win.byref(m),0)==0:
            time.sleep(1)
            break
    print('VIRTUAL_CURRENT',desktop(),flush=True)
select_display()
(exe.parent/'override.cfg').write_text(
    '[display]\nwindow/size/mode=0\nwindow/size/mode.drenovar_pc=0\nwindow/size/borderless=true\n'
    f'window/size/window_width_override.drenovar_pc={width}\n'
    f'window/size/window_height_override.drenovar_pc={height}\n','utf-8')
log = root/'engine.log'
# Windows Server has no audio endpoint. Keep all engine errors fatal.
print('TEST_SCOPE renderer=windowed audio=Dummy sound=untested')
class AuthInfo(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass  # No user input, URLs or headers in the runner log.

    def parse_request(self):
        if not super().parse_request():
            self.server.unexpected += 1
            return False
        # account_flow.gd gives its built-in offline town the literal LOCAL_PLAYER value.
        if (self.command != "GET" or self.path != "/api/auth/info"
                or "X-Drenovar-Session" in self.headers
                or self.headers.get("X-Drenovar-Player") not in (None, "first-launch")
                or self.headers.get("Content-Length", "0") != "0" or "Transfer-Encoding" in self.headers):
            self.server.unexpected += 1
            self.send_error(403)
            return False
        return True

    def do_GET(self):
        self.server.info_calls += 1
        payload = b'{"api_version":6,"accounts":{"email":true,"guest":true,"google":false}}'
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(payload)


with ThreadingHTTPServer(("127.0.0.1", 0), AuthInfo) as server:
    server.info_calls = server.unexpected = 0
    listener = threading.Thread(target=server.serve_forever, daemon=True)
    listener.start()
    endpoint = f'http://127.0.0.1:{server.server_port}'
    cmd = [str(exe),'--audio-driver','Dummy','--resolution',size,'--windowed','--log-file',str(log),'--',
           '--server='+endpoint,'--old-server='+endpoint,'--hosted',
           '--autoplay-out='+str(dest),'--autoplay=accounts','--autoplay-step=first',
           '--autoplay-skip-at=20','--autoplay-check-email-form','--autoplay-quit']
    print('NATIVE_START',build,size,lang,time.time(),flush=True)
    start=time.monotonic()
    try:
        process=subprocess.Popen(cmd,cwd=exe.parent,env=env,stdout=subprocess.DEVNULL,stderr=subprocess.STDOUT)
        try:
            rc=process.wait(timeout=1260)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
            rc='timeout'
    finally:
        server.shutdown()
        listener.join()
seconds=round(time.monotonic()-start,3)
lines=log.read_text(encoding='utf-8',errors='replace').splitlines() if log.exists() else []
errors=[line[:240] for line in lines if 'ERROR:' in line or 'SCRIPT ERROR' in line]
for line in lines:
    if re.search(r'(WARNING:|^Godot Engine|Vulkan|Direct3D|OpenGL|D3D12|ERROR:|SCRIPT ERROR)',line):
        print('ENGINE',line[:190])
out=dest/'autoplay-accounts.json'
data=json.loads(out.read_text('utf-8')) if out.exists() else {}
summary={k:data.get(k) for k in ['build','passed','finished','failures','platform','language',
    'entry_requests','launch_seconds','skip_timing','all_frames','loading_frames','skip_to_save_window_ms','screenshots']}
checks=data.get('checks',[])
summary.update(auth_info_calls=server.info_calls,unexpected_requests=server.unexpected,
               zip_sha=sha,pck_sha=pack,runtime_s=seconds,exit_code=rc,errors=len(errors),
               checks=len(checks),checks_ok=sum(c.get('ok')==True for c in checks))
print('NATIVE_REPORT',json.dumps(summary,ensure_ascii=True),flush=True)
(dest/'summary.json').write_text(json.dumps(summary,indent=2),'utf-8')
if rc!=0 or not data.get('passed') or not checks or errors or str(data['build'])!=build:
    raise SystemExit('Native first-launch validation failed')
if not data.get('finished') or data['language'] != lang or not all(c.get('ok') for c in checks):
    raise SystemExit('Language or first-launch checks failed')
requests = data['entry_requests']
if server.unexpected or server.info_calls != 1 or requests['game'] != server.info_calls:
    raise SystemExit('Expected exactly one unauthenticated GET /api/auth/info on loopback')
if requests['game'] != requests['before_email'] or requests['legacy'] != 0:
    raise SystemExit('Email sign-in should not submit anything on open')
if data['vault']['profiles'] != 0 or data['vault']['active_player']:
    raise SystemExit('Unexpected profile on runner')
for suffix in ('first-launch-loading','save-window','email-form'):
    shot, = dest.glob('??-'+suffix+'.png')
    with open(shot, 'rb') as src:
        header=src.read(24)
    actual=(int.from_bytes(header[16:20],'big'),int.from_bytes(header[20:24],'big'))
    print('MEASURED_VIEW_SIZE',suffix,actual)
    if actual != (width,height):
        raise SystemExit('Viewport size differs from requested dimensions')
    if shot.stat().st_size<1024:
        raise SystemExit('Invalid screenshot')
