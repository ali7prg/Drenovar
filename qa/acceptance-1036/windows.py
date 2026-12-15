"""Run only the shipped first-launch flow on a clean Windows runner. No sign-in or game writes."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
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
expected = {'1035':'f63db9c6512ebf371e0f13a194c4044508f1cb245d83e8d7c1ff63e1ac979fe7',
            '1036':'c39d5d0b6d6c42562d235ca57540f909866c6923449c9e7e8f33e042938adcfc'}
if build=='1035':
    url = 'https://github.com/ali7prg/Drenovar/releases/download/desktop-v0.6.0-b1035-pc1/'+zip_name
    subprocess.run(['curl.exe','-fLsS','--retry','3',url,'-o',str(temp/zip_name)],check=True)
    path = temp / zip_name
else:
    path, = (temp/'artifact').rglob(zip_name)

def digest(file):
    h = hashlib.sha256()
    with open(file,'rb') as f:
        for chunk in iter(lambda: f.read(1048576), b''):
            h.update(chunk)
    return h.hexdigest()

sha = digest(path)
print('WINDOWS_ZIP', build, sha, flush=True)
if sha != expected[build]:
    raise ValueError('Archive changed')
with zipfile.ZipFile(path) as archive:
    if archive.testzip() is not None:
        raise ValueError('Corrupted ZIP')
    archive.extractall(root/'app')
exe = root/'app'/'DRENOVAR'/'DRENOVAR.exe'
pck = exe.with_suffix('.pck')
pack = digest(pck)
print('WINDOWS_PCK',pack,flush=True)
if build=='1036' and pack!='8419c47565d92f0c17d8356a228e9a1c1743e584c3665beeb2341464ac200376':
    raise ValueError('RC9 pack changed')
# --hosted keeps the real accounts screen, both endpoints are unused local ports.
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
cmd = [str(exe),'--audio-driver','Dummy','--resolution',size,'--windowed','--log-file',str(log),'--',
       '--server=http://127.0.0.1:1','--old-server=http://127.0.0.1:1','--hosted',
       '--autoplay-out='+str(dest),'--autoplay=accounts','--autoplay-step=first',
       '--autoplay-skip-at=20','--autoplay-quit']
print('NATIVE_START',build,size,lang,time.time(),flush=True)
start=time.monotonic()
process=subprocess.Popen(cmd,cwd=exe.parent,env=env,stdout=subprocess.DEVNULL,stderr=subprocess.STDOUT)
try:
    rc=process.wait(timeout=1260)
except subprocess.TimeoutExpired:
    process.kill()
    process.wait()
    rc='timeout'
seconds=round(time.monotonic()-start,3)
lines=log.read_text(encoding='utf-8',errors='replace').splitlines() if log.exists() else []
errors=[line[:240] for line in lines if 'ERROR:' in line or 'SCRIPT ERROR' in line]
for line in lines:
    if re.search(r'(WARNING:|^Godot Engine|Vulkan|Direct3D|OpenGL|D3D12|ERROR:|SCRIPT ERROR)',line):
        print('ENGINE',line[:190])
out=dest/'autoplay-accounts.json'
data=json.loads(out.read_text('utf-8')) if out.exists() else {}
summary={k:data.get(k) for k in ['build','passed','finished','failures','platform','language',
    'launch_seconds','skip_timing','all_frames','loading_frames','skip_to_save_window_ms','screenshots']}
checks=data.get('checks',[])
summary.update(zip_sha=sha,pck_sha=pack,runtime_s=seconds,exit_code=rc,errors=len(errors),
               checks=len(checks),checks_ok=sum(c.get('ok')==True for c in checks))
print('NATIVE_REPORT',json.dumps(summary,ensure_ascii=True),flush=True)
(dest/'summary.json').write_text(json.dumps(summary,indent=2),'utf-8')
if rc!=0 or not data.get('passed') or not checks or errors or str(data['build'])!=build:
    raise SystemExit('Native first-launch validation failed')
if data['vault']['profiles'] != 0 or data['vault']['active_player']:
    raise SystemExit('Unexpected profile on runner')
for suffix in ('first-launch-loading','save-window'):
    shot, = dest.glob('??-'+suffix+'.png')
    with open(shot, 'rb') as src:
        header=src.read(24)
    actual=(int.from_bytes(header[16:20],'big'),int.from_bytes(header[20:24],'big'))
    print('MEASURED_VIEW_SIZE',suffix,actual)
    if actual != (width,height):
        raise SystemExit('Viewport size differs from requested dimensions')
    if shot.stat().st_size<1024:
        raise SystemExit('Invalid screenshot')
