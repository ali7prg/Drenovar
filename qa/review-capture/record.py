import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import time
import urllib.request
import zipfile

workspace = Path(os.environ["GITHUB_WORKSPACE"])
tools = workspace / "qa" / "review-capture"
base = Path(os.environ["RUNNER_TEMP"]) / "review"
out = base / "evidence"
out.mkdir(parents=True)
profile = base / "profile"
profile.mkdir()
clock = base / "clock.bin"
clock.write_bytes(bytes(16))
archive = base / "windows.zip"
uri = "https://github.com/ali7prg/Drenovar/releases/download/desktop-v0.6.0-b1035-pc1/DRENOVAR-Windows-x64.zip"
subprocess.run(["curl.exe", "-fLsS", "--retry", "2", uri, "-o", str(archive)], check=True)
with archive.open("rb") as stream:
    if hashlib.file_digest(stream, "sha256").hexdigest() != "f63db9c6512ebf371e0f13a194c4044508f1cb245d83e8d7c1ff63e1ac979fe7":
        raise RuntimeError("Windows release checksum did not match")
with zipfile.ZipFile(archive) as asset:
    asset.extractall(base)
game = base / "DRENOVAR"
(game / "override.cfg").write_text(
    '[application]\nrun/flush_stdout_on_print=true\n'
    '[autoload]\nReviewDirector="*' + (tools / "director.gd").as_posix() + '"\n'
    '[display]\nwindow/size/window_width_override.drenovar_pc=960\n'
    'window/size/window_height_override.drenovar_pc=540\n'
    'window/size/mode.drenovar_pc=0\n',
    encoding="utf-8",
)
env = {
    **os.environ,
    "APPDATA": str(profile),
    "DRENOVAR_LANGUAGE": "en",
    "DRENOVAR_PC_WINDOW": "keep",
    "DRENOVAR_PC_GRAPHICS": "balanced",
    "VCLOCK_FILE": str(clock),
    "TRAILER_PORTABLE_CLOCK": "1",
    "TRAILER_SCENE": "s_sample",
    "TRAILER_OUT": out.as_posix(),
    "TRAILER_FPS": "30",
}
subprocess.run(
    [
        str(game / "DRENOVAR.exe"),
        "--rendering-driver", "d3d12",
        "--windowed", "--resolution", "960x540",
        "--fixed-fps", "30", "--write-movie", (base / "sample.avi").as_posix(),
        "--log-file", (out / "game.log").as_posix(),
        "--", "--server=http://127.0.0.1:9",
    ],
    cwd=game, env=env, timeout=980, check=True,
)
manifest = json.loads((out / "takes.json").read_text(encoding="utf-8"))
take = next(take for take in manifest["takes"] if take["name"] == "capture_sample")
frames = take["to"] - take["from"] + 1
ffmpeg = shutil.which("ffmpeg")
if ffmpeg is None:
    raise RuntimeError("FFmpeg unavailable")
subprocess.run(
    [
        ffmpeg, "-hide_banner", "-loglevel", "error", "-y",
        "-ss", str(take["from"] / 30), "-i", str(base / "sample.avi"),
        "-t", str(frames / 30), "-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
        "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart",
        str(out / "DRENOVAR-1035-Windows-sample.mp4"),
    ],
    check=True,
)
