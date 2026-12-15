"""Stitch contiguous in-engine frames. Mix the original cues on their report clock.
Usage: python film.py path/to/downloaded-artifacts output-folder
"""
from pathlib import Path
import json
import os
import shutil
import statistics
import subprocess
import sys
from tempfile import TemporaryDirectory

project = Path(__file__).resolve().parents[2] / 'godot/project'
source, dest = map(Path, sys.argv[1:3])
dest.mkdir(parents=True, exist_ok=True)
folders = sorted(p.parent for p in source.rglob('stats.json'))
reports = [json.loads((p / 'stats.json').read_text()) for p in folders]
assert reports and len(reports) in (1, 4)
samples, shots = [], {}
for folder, data in zip(folders, reports):
    assert data['mode'] == 'fixed' and data['verdict'] and data['settled']
    assert data['fps_clock'] == 20 and data['frames'] == 1001
    assert data['system'] == reports[0]['system'] and data['size'] == reports[0]['size']
    assert data['cues'] == reports[0]['cues']
    start = data['first_frame']
    for n, us in enumerate(data['timer_usec'], start):
        assert n not in shots
        shots[n] = folder / f'{n:05d}.jpg'
        assert shots[n].is_file()
        samples.append(us/1000)
assert sorted(shots) == list(range(1001))
if os.getenv('GITHUB_ACTIONS'):
    assert len(folders) == 4 and reports[0]['system'] == 'Windows'
for n, label in [(101,'appearance'), (178,'pierce'), (433,'toll'), (648,'crown'),
                 (669,'breach'), (925,'death'), (993,'result')]:
    shutil.copyfile(shots[n], dest / f'{label}.jpg')
measurements = {
    'mode': 'Fixed 20 Hz offline replay. Elapsed render times exclude JPEG encoding. Not real-time gameplay FPS.',
    'capture_system':reports[0]['system'], 'size':reports[0]['size'], 'frames':len(samples),
    'frame_ms': {'p50':statistics.median(samples),'p95':sorted(samples)[int(.95*len(samples))],
                 'maximum':max(samples),'average':statistics.mean(samples)},
    'hosts': [{key:d[key] for key in ('slice','system','cpu','renderer','saved','peak_static',
        'peak_video','peak_draws','peak_primitives','max_ik_error','states','hits')} for d in reports],
}
for key in ('cpu_render_ms','gpu_render_ms'):
    values = [x for d in reports for x in d[key] if x > 0]
    measurements[key] = statistics.median(values) if values else None
(dest/'measurements.json').write_text(json.dumps(measurements,indent=2))
print('REPLAY_MEASUREMENTS',json.dumps(measurements),flush=True)
# The runtime is muted on build agents. Recreate the soundtrack from the shipped audio
# at the same event times. No interpolation, cuts, zooms, captions or colour grading.
with TemporaryDirectory() as tmp:
    for n, jpg in shots.items():
        try:
            os.link(jpg,Path(tmp)/jpg.name)
        except OSError:
            shutil.copyfile(jpg,Path(tmp)/jpg.name)
    args = ['ffmpeg','-nostdin','-loglevel','error','-y','-framerate','20','-i',str(Path(tmp)/'%05d.jpg')]
    filters=[]
    for i, (time, name, gain) in enumerate(reports[0]['cues'], 1):
        assert name.isidentifier()
        args += ['-i',str(project/'grave/audio'/f'{name}.ogg')]
        filters.append(f'[{i}:a]volume={gain}dB,adelay={round(1000*time)}:all=1[f{i}]')
    count = len(filters)
    args += ['-stream_loop','-1','-i',str(project/'assets/forest_rescue/audio/fr_forest_wind.ogg')]
    filters.append(f'[{count+1}:a]atrim=duration=50.05,volume=-14dB,afade=t=out:st=0:d=2[trees]')
    filters.append(f'[{count+1}:a]atrim=duration=50.05,volume=-16dB,afade=t=in:st=46:d=2[end]')
    filters.append(''.join(f'[f{i+1}]' for i in range(count))+
                   f'[trees][end]amix=inputs={count+2}:normalize=0,alimiter=limit=0.91[a]')
    args += ['-filter_complex',';'.join(filters),'-map','0:v','-map','[a]','-c:v','libx264',
             '-pix_fmt','yuv420p','-crf','16','-c:a','aac','-b:a','192k','-t','50.05',
             '-movflags','+faststart',str(dest/'DRENOVAR-Gravedigger.mp4')]
    subprocess.run(args,check=True)
    subprocess.run(['ffmpeg','-v','error','-xerror','-i',str(dest/'DRENOVAR-Gravedigger.mp4'),
                    '-f','null','-'],check=True)
