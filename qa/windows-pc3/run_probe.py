import ctypes as ct
from ctypes import wintypes as wt
import hashlib, json, os, pathlib, subprocess, time, zipfile
root=pathlib.Path(os.environ['RUNNER_TEMP'])/'win-probe'
root.mkdir()
archive=root/'windows.zip'
subprocess.run(['curl.exe','-fsSL','--retry','3','https://github.com/ali7prg/Drenovar/releases/download/desktop-v0.6.0-b1032-pc3/DRENOVAR-Windows-x64.zip','-o',str(archive)],check=True)
with archive.open('rb') as f: assert hashlib.file_digest(f,'sha256').hexdigest()=='7bb22821fb5ff043a443c84eabcf29224290f9b94a48a6fc607fab52fa2c7ab4'
with zipfile.ZipFile(archive) as z: z.extractall(root)
toolszip=root/'godot.zip'
subprocess.run(['curl.exe','-fsSL','--retry','3','https://github.com/godotengine/godot/releases/download/4.6.3-stable/Godot_v4.6.3-stable_win64.exe.zip','-o',str(toolszip)],check=True)
with zipfile.ZipFile(toolszip) as z:z.extractall(root/'tools')
u=ct.windll.user32
u.SetProcessDPIAware()
exe=root/'DRENOVAR/DRENOVAR.exe'
script=pathlib.Path('qa/windows-pc3/window_probe.gd').resolve()
env={**os.environ,'QA_PROBE':str(root),'APPDATA':str(root/'profile')}
(root/'profile').mkdir()
def start(phase):
    return subprocess.Popen([str(root/'tools/Godot_v4.6.3-stable_win64.exe'),'--main-pack',str(exe.with_suffix('.pck')),'--audio-driver','Dummy','--log-file',str(root/(phase+'.log')),'-s',str(script)],env={**env,'QA_PHASE':phase},cwd=exe.parent)
def state(tag):
    if tag!='ready': (root/'cmd').write_text(tag)
    f=root/(tag+'.json')
    end=time.monotonic()+175
    while time.monotonic()<end:
        if f.is_file() and f.stat().st_size:
            d=json.loads(f.read_text('utf8'))
            print('PROBE_STATE',json.dumps(d),flush=True)
            return d
        time.sleep(.15)
    raise TimeoutError(tag)
p=start('input')
try:
    state('ready')
    handles=[]
    @ct.WINFUNCTYPE(wt.BOOL,wt.HWND,wt.LPARAM)
    def collect(h,_):
        pid=wt.DWORD()
        u.GetWindowThreadProcessId(h,ct.byref(pid))
        if pid.value==p.pid and u.IsWindowVisible(h): handles.append(h)
        return True
    u.EnumWindows(collect,0)
    h=handles[0];u.SetForegroundWindow(h)
    rect=wt.RECT();u.GetClientRect(h,ct.byref(rect))
    pt=wt.POINT(rect.right//2,rect.bottom//2);u.ClientToScreen(h,ct.byref(pt))
    u.SetCursorPos(pt.x,pt.y); time.sleep(.4)
    before=state('before')
    for i in range(3):
        u.mouse_event(0x0800,0,0,120,0);time.sleep(.18)
    wheel=state('wheel')
    u.mouse_event(0x8,0,0,0,0)
    for i in range(1,13):
        u.SetCursorPos(pt.x-i*7,pt.y+i*2);time.sleep(.09)
    u.mouse_event(0x10,0,0,0,0)
    state('drag')
    world=state('world')
    u.keybd_event(0x24,0,0,0);time.sleep(.12);u.keybd_event(0x24,0,2,0)
    state('home')
    r=wt.RECT();u.GetWindowRect(h,ct.byref(r));u.SetWindowPos(h,0,r.left+46,r.top+23,0,0,0x0001|0x0004)
    time.sleep(.5)
    state('moved')
    u.PostMessageW(h,0x10,0,0);p.wait(timeout=40)
finally:
    if p.poll() is None: p.kill()
q=start('restore')
try:q.wait(timeout=100)
finally:
    if q.poll() is None:q.kill()
print((root/'restore.log').read_text('utf8',errors='replace')[-3000:])
