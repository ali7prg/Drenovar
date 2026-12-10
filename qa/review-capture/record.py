import json
import os
from pathlib import Path
import shutil
import subprocess

workspace = Path(os.environ["GITHUB_WORKSPACE"])
tools = workspace / "qa" / "review-capture"
base = Path(os.environ["RUNNER_TEMP"]) / "review"
out = base / "evidence"
out.mkdir(parents=True)
profile = base / "profile"
profile.mkdir()
exe = next((base / "source").rglob("DRENOVAR.exe"))
game = exe.parent
assert (game / "DRENOVAR.pck").is_file()
(game / "override.cfg").write_text(
    '[application]\nrun/flush_stdout_on_print=true\n'
    '[autoload]\nReviewDirector="*' + (tools / "director.gd").as_posix() + '"\n'
    '[display]\nwindow/size/window_width_override.drenovar_pc=768\n'
    'window/size/window_height_override.drenovar_pc=432\n'
    'window/size/mode.drenovar_pc=0\n',
    encoding="utf-8",
)
env = {
    **os.environ,
    "APPDATA": str(profile),
    "DRENOVAR_LANGUAGE": "en",
    "DRENOVAR_PC_WINDOW": "keep",
    "DRENOVAR_PC_GRAPHICS": "light",
    "TRAILER_SCENE": "s_sample",
    "TRAILER_OUT": out.as_posix(),
    "TRAILER_FPS": "30",
}
video = base / "sample.avi"
timed_out = False
try:
    subprocess.run(
        [
            str(exe), "--rendering-driver", "d3d12",
            "--windowed", "--resolution", "768x432",
            "--fixed-fps", "30", "--write-movie", video.as_posix(),
            "--log-file", (out / "game.log").as_posix(),
            "--", "--server=http://127.0.0.1:9",
        ],
        cwd=game, env=env, timeout=270, check=True,
    )
except subprocess.TimeoutExpired:
    timed_out = True
    print("Windows executable did not finish the sample within 270 seconds.", flush=True)

ffmpeg = shutil.which("ffmpeg")
if ffmpeg is None:
    subprocess.run(["python", "-m", "pip", "install", "-q", "imageio-ffmpeg"], check=True)
    import imageio_ffmpeg
    ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()
manifest = out / "takes.json"
if timed_out or not manifest.is_file():
    if video.is_file() and video.stat().st_size > 1024:
        subprocess.run(
            [
                ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-i", str(video),
                "-t", "30", "-c:v", "libx264", "-preset", "veryfast", "-crf", "20",
                "-pix_fmt", "yuv420p", "-c:a", "aac", "-movflags", "+faststart",
                str(out / "DRENOVAR-interrupted-render.mp4"),
            ],
            check=False,
        )
    raise SystemExit(2)

take = next(take for take in json.loads(manifest.read_text(encoding="utf-8"))["takes"] if take["name"] == "capture_sample")
frames = take["to"] - take["from"] + 1
subprocess.run(
    [
        ffmpeg, "-hide_banner", "-loglevel", "error", "-y",
        "-ss", str(take["from"] / 30), "-i", str(video),
        "-t", str(frames / 30), "-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
        "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart",
        str(out / "DRENOVAR-Windows-sample.mp4"),
    ],
    check=True,
)
