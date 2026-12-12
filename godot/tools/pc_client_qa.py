#!/usr/bin/env python3
"""Acceptance run of a published DRENOVAR PC archive on Windows, macOS or Linux.

Unzips the archive into a clean folder, starts the game's executable (no editor, no repository
files), and lets its autopilot (src/pc/pc_autoplay.gd) play the routes:
  full     test realm: settlement, camera, building, troops, forest, move order, guardian fight,
           world map, hunt on Velkor or Rootbreaker, battle, back home     (needs --server)
  restart  the same realm after the restart                               (needs --server)
  live     the production server without an account: launch, account window, camera
  buttons  test realm: every window and every button clicked with the mouse  (needs --server)
Each run writes autoplay-<route>.json and screenshots; the game's own log (godot.log) is copied.
Optionally records the screen with ffmpeg (Windows: gdigrab, Linux: x11grab, macOS: avfoundation).

Usage:
  python3 pc_client_qa.py --zip DRENOVAR-Windows-x64.zip --out qa-out [--server http://127.0.0.1:8801]
                          [--routes full,restart,live] [--record] [--timeout 5400]
"""
import argparse
import json
import os
import platform
import shutil
import signal
import stat
import subprocess
import sys
import time
import zipfile


def unzip(archive, target):
    """Extracts keeping Unix modes and symlinks (zipfile alone drops them)."""
    if os.path.isdir(target):
        shutil.rmtree(target)
    os.makedirs(target)
    if platform.system() == "Darwin":
        # ditto keeps the app bundle's symlinks, modes and signature exactly as Finder would.
        subprocess.run(["ditto", "-x", "-k", archive, target], check=True)
        return
    with zipfile.ZipFile(archive) as z:
        for entry in z.infolist():
            path = os.path.join(target, entry.filename)
            mode = entry.external_attr >> 16
            if entry.is_dir():
                os.makedirs(path, exist_ok=True)
                continue
            os.makedirs(os.path.dirname(path), exist_ok=True)
            if stat.S_ISLNK(mode) and platform.system() != "Windows":
                os.symlink(z.read(entry).decode(), path)
                continue
            with open(path, "wb") as out:
                out.write(z.read(entry))
            if mode and platform.system() != "Windows":
                os.chmod(path, stat.S_IMODE(mode))


def executable(root):
    system = platform.system()
    for base, dirs, files in os.walk(root):
        for name in files:
            full = os.path.join(base, name)
            if system == "Windows" and name == "DRENOVAR.exe":
                return full
            if system == "Linux" and name == "DRENOVAR.x86_64":
                return full
            if system == "Darwin" and full.endswith(".app/Contents/MacOS/DRENOVAR"):
                return full
    raise SystemExit("no DRENOVAR executable in " + root)


def user_dir():
    system = platform.system()
    if system == "Windows":
        return os.path.join(os.environ["APPDATA"], "Godot", "app_userdata", "DRENOVAR")
    if system == "Darwin":
        return os.path.expanduser("~/Library/Application Support/Godot/app_userdata/DRENOVAR")
    base = os.environ.get("XDG_DATA_HOME", os.path.expanduser("~/.local/share"))
    return os.path.join(base, "godot", "app_userdata", "DRENOVAR")


def start_recording(path):
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        return None
    system = platform.system()
    fps = os.environ.get("QA_RECORD_FPS", "4")
    if system == "Windows":
        source = ["-f", "gdigrab", "-framerate", fps, "-i", "desktop"]
    elif system == "Linux" and os.environ.get("DISPLAY"):
        source = ["-f", "x11grab", "-framerate", fps, "-video_size", os.environ.get("QA_SCREEN", "1920x1080"), "-i", os.environ["DISPLAY"]]
    elif system == "Darwin":
        # The main display through AVFoundation (a CI Mac's session allows screen capture).
        source = ["-f", "avfoundation", "-capture_cursor", "1", "-framerate", fps, "-i", os.environ.get("QA_MAC_SCREEN", "Capture screen 0:none")]
    else:
        return None
    command = [ffmpeg, "-y", "-loglevel", "error"] + source + ["-vf", "scale=1280:-2", "-c:v", "libx264", "-preset", "veryfast",
                                                              "-crf", "31", "-pix_fmt", "yuv420p", path]
    flags = subprocess.CREATE_NEW_PROCESS_GROUP if system == "Windows" else 0
    return subprocess.Popen(command, stdin=subprocess.PIPE, creationflags=flags)


def stop_recording(process):
    if process is None:
        return
    try:
        process.communicate(b"q", timeout=30)
    except Exception:
        process.kill()


def shrink_screenshots(out):
    """PNG screenshots → 1280-wide JPEG (ffmpeg), so a results commit stays small."""
    ffmpeg = shutil.which("ffmpeg")
    for base, dirs, files in os.walk(out):
        for name in files:
            if not name.endswith(".png"):
                continue
            path = os.path.join(base, name)
            if ffmpeg and subprocess.run([ffmpeg, "-y", "-loglevel", "error", "-i", path, "-vf", "scale='min(1280,iw)':-2", "-q:v", "4",
                                          path[:-4] + ".jpg"]).returncode == 0:
                os.remove(path)


def run_route(exe, route, args, out):
    route_out = os.path.join(out, route)
    os.makedirs(route_out, exist_ok=True)
    user_args = ["--autoplay=" + route, "--autoplay-out=" + os.path.abspath(route_out), "--autoplay-quit"]
    if args.server and route in ("full", "restart", "buttons"):
        user_args += ["--server=" + args.server, "--autoplay-fast"]
    command = [exe, "--"] + user_args
    print("RUN", " ".join(command), flush=True)
    log = open(os.path.join(route_out, "stdout.log"), "w")
    started = time.time()
    process = subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT, cwd=os.path.dirname(exe))
    try:
        code = process.wait(timeout=args.timeout)
    except subprocess.TimeoutExpired:
        process.kill()
        code = "timeout"
    log.close()
    seconds = round(time.time() - started, 1)
    logs = os.path.join(user_dir(), "logs")
    if os.path.isdir(logs):
        for name in os.listdir(logs):
            shutil.copy(os.path.join(logs, name), os.path.join(route_out, name))
    report_path = os.path.join(route_out, "autoplay-%s.json" % route)
    report = json.load(open(report_path)) if os.path.exists(report_path) else {}
    print("ROUTE %s exit=%s seconds=%s checks=%d failures=%d finished=%s" % (route, code, seconds, len(report.get("checks", [])),
                                                                 len(report.get("failures", [])), report.get("finished", True)), flush=True)
    if not report.get("finished", True):
        print("  (stopped before its end; the checks above are the ones it reached)", flush=True)
    for failure in report.get("failures", []):
        print("  FAIL", failure, flush=True)
    if report.get("buttons_summary"):
        summary = report["buttons_summary"]
        print("  BUTTONS windows=%s clicked=%s results=%s reaction_p50=%s p95=%s max=%s" % (
            summary.get("windows"), summary.get("clicked"), summary.get("results"), summary.get("reaction", {}).get("p50_ms"),
            summary.get("reaction", {}).get("p95_ms"), summary.get("reaction", {}).get("max_ms")), flush=True)
        for row in report.get("buttons", []):
            if row.get("result") not in ("ok", "skipped", "disabled"):
                print("   ", row.get("result"), row.get("window"), "›", row.get("button"), row.get("error", ""), flush=True)
        for item in report.get("layout", []):
            print("    LAYOUT", item.get("window"), "›", item.get("control"), ":", item.get("problem"), flush=True)
    for name, seg in sorted(report.get("segments", {}).items()):
        if seg.get("frames"):
            print("  SEGMENT %-26s frames=%5d fps_avg=%6.1f p50=%7.1f p95=%7.1f p99=%8.1f max=%8.1f >33=%3d >50=%3d >100=%3d" % (
                name, seg["frames"], seg.get("fps_avg", 0), seg.get("p50_ms", 0), seg.get("p95_ms", 0), seg.get("p99_ms", 0),
                seg.get("max_ms", 0), seg.get("over_33", 0), seg.get("over_50", 0), seg.get("over_100", 0)), flush=True)
    platform_info = report.get("platform", {})
    if platform_info:
        print("  PLATFORM", {k: platform_info.get(k) for k in ("os", "os_version", "cpu", "cpu_threads", "memory_mb", "gpu", "gpu_vendor", "renderer", "driver", "window", "screen")}, flush=True)
    return {"route": route, "exit": code, "seconds": seconds, "passed": code == 0 and report.get("passed", False),
            "finished": report.get("finished", True), "checks": len(report.get("checks", [])),
            "failures": report.get("failures", []), "segments": report.get("segments", {}), "platform": report.get("platform", {})}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--zip", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--clean", default=None, help="clean folder to unzip into")
    parser.add_argument("--server", default="")
    parser.add_argument("--routes", default="full,restart,live")
    parser.add_argument("--record", action="store_true")
    parser.add_argument("--timeout", type=int, default=5400)
    parser.add_argument("--jpeg", action="store_true", help="convert screenshots to JPEG at the end")
    args = parser.parse_args()
    os.makedirs(args.out, exist_ok=True)
    clean = args.clean or os.path.join(os.path.dirname(os.path.abspath(args.out)), "clean-folder")
    unzip(args.zip, clean)
    exe = executable(clean)
    print("EXECUTABLE", exe, flush=True)
    if os.path.isdir(user_dir()):
        shutil.rmtree(user_dir())   # a first launch: no saved session, no caches from earlier runs
    results = []
    for index, route in enumerate([r for r in args.routes.split(",") if r]):
        recording = start_recording(os.path.join(args.out, "video-%s.mp4" % route)) if args.record and index == 0 else None
        try:
            results.append(run_route(exe, route, args, args.out))
        finally:
            stop_recording(recording)
    if args.jpeg:
        shrink_screenshots(args.out)
    summary = {"system": platform.platform(), "machine": platform.machine(), "zip": os.path.basename(args.zip), "results": results}
    json.dump(summary, open(os.path.join(args.out, "summary.json"), "w"), indent=2)
    print(json.dumps(summary, indent=2)[:6000])
    return 0 if all(r["passed"] for r in results) else 1


if __name__ == "__main__":
    sys.exit(main())
