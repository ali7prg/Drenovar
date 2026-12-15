#!/usr/bin/env python3
"""Packs the Godot desktop exports into the three downloadable archives of a PC build.

  DRENOVAR-Windows-x64.zip     DRENOVAR/DRENOVAR.exe + DRENOVAR.pck + README.txt
  DRENOVAR-macOS-Universal.zip DRENOVAR.app (Apple Silicon + Intel, ad-hoc signed) + README.txt
  DRENOVAR-Linux-x64.zip       DRENOVAR/DRENOVAR.x86_64 (executable) + DRENOVAR.pck + README.txt

Entries keep their Unix modes (the Linux binary and the app's executables stay executable when
unzipped with unzip, Archive Utility or a file manager); the macOS bundle is copied entry by entry
from Godot's own zip, so its code signature and symlinks are untouched. SHA256.txt lists the
archives and the source commit.

Usage: python3 package_desktop.py <export dir> <dist dir> --version V --build N --commit SHA
"""
import argparse
import hashlib
import os
import stat
import zipfile

STAMP = (2026, 11, 30, 0, 0, 0)

README = """DRENOVAR {version} (build {build}) for {platform}
Source: github.com/ali7prg/Drenovar, commit {commit}

How to start
{start}

Controls
  Left mouse button   select a building, a squad, a target; drag to move the map
  Right/middle button drag the map
  Mouse wheel         zoom (over a window: scroll the list)
  W A S D / arrows    move the camera (Shift: faster)
  Q / E               turn the world map
  + / - , PgUp/PgDn   zoom
  Home                back to the settlement
  Esc                 close the window
  F11 or Alt+Enter    full screen / window{mac_keys}

Settings: Menu > Smoothness on this device: full screen, graphics quality (High / Balanced),
power saving. The game remembers the window size and the choices.

Account: no email or password at the start. The first launch plays the intro at once;
"Played before? Sign in" (top left) opens your settlement with a 6-digit code from an email.
After the intro: "Save settlement" (enter your email, then the code we send: any email provider
works) or "Sign in to an existing account". Menu > Account: Switch account, Sign out. Sign-in
keys are stored for your Windows user (DPAPI); updating keeps your settlement.
"""

START = {
    "Windows 10/11 (64-bit)": """  1. Unzip the archive (right click > Extract All), open the DRENOVAR folder.
  2. Run DRENOVAR.exe. Keep DRENOVAR.pck next to it.
  3. To watch the offline battle, run Gravedigger.cmd instead. It plays a test server
     recording inside the game without opening your account or granting rewards.
     This release candidate is unsigned.""",
    "macOS 11 or later (Apple Silicon and Intel)": """  1. Unzip the archive (double click) and move DRENOVAR.app to Applications.
  2. The app is not notarized by Apple. Open it once with right click > Open > Open.
     On macOS 15 or later: open it, then System Settings > Privacy & Security >
     "Open Anyway". (Terminal alternative: xattr -dr com.apple.quarantine /Applications/DRENOVAR.app)""",
    "Linux x86_64": """  1. Unzip the archive: unzip DRENOVAR-Linux-x64.zip
  2. Run ./DRENOVAR/DRENOVAR.x86_64 (Vulkan drivers required: Mesa 22+ or a vendor driver).
     If the file manager unpacked it without the executable bit: chmod +x DRENOVAR.x86_64""",
}


def info(name, mode):
    entry = zipfile.ZipInfo(name, STAMP)
    entry.compress_type = zipfile.ZIP_DEFLATED
    entry.create_system = 3   # Unix: external_attr carries the mode
    entry.external_attr = (mode & 0xFFFF) << 16
    return entry


def add_file(archive, path, name, mode=None):
    if mode is None:
        mode = stat.S_IFREG | (0o755 if os.access(path, os.X_OK) else 0o644)
    with open(path, "rb") as source:
        archive.writestr(info(name, mode), source.read(), compresslevel=6)


def readme(platform, args, mac_keys=""):
    return README.format(version=args.version, build=args.build, platform=platform, commit=args.commit,
                         start=START[platform], mac_keys=mac_keys).encode()


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("export")
    parser.add_argument("dist")
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--only", default="", help="pack one platform only: windows, linux or macos")
    args = parser.parse_args()
    os.makedirs(args.dist, exist_ok=True)
    made = []

    wanted = lambda name: not args.only or args.only == name

    if wanted("windows"):
        windows = os.path.join(args.dist, "DRENOVAR-Windows-x64.zip")
        with zipfile.ZipFile(windows, "w") as z:
            add_file(z, os.path.join(args.export, "windows", "DRENOVAR.exe"), "DRENOVAR/DRENOVAR.exe", stat.S_IFREG | 0o755)
            add_file(z, os.path.join(args.export, "windows", "DRENOVAR.pck"), "DRENOVAR/DRENOVAR.pck")
            for extra in sorted(os.listdir(os.path.join(args.export, "windows"))):
                if extra.lower().endswith(".dll"):
                    add_file(z, os.path.join(args.export, "windows", extra), "DRENOVAR/" + extra)
            z.writestr(info("DRENOVAR/Gravedigger.cmd", stat.S_IFREG | 0o644), b'@echo off\r\n"%~dp0DRENOVAR.exe" -- --gravedigger-replay\r\n')
            z.writestr(info("DRENOVAR/README.txt", stat.S_IFREG | 0o644), readme("Windows 10/11 (64-bit)", args).replace(b"\n", b"\r\n"))
        made.append(windows)

    if wanted("linux"):
        linux = os.path.join(args.dist, "DRENOVAR-Linux-x64.zip")
        with zipfile.ZipFile(linux, "w") as z:
            add_file(z, os.path.join(args.export, "linux", "DRENOVAR.x86_64"), "DRENOVAR/DRENOVAR.x86_64", stat.S_IFREG | 0o755)
            add_file(z, os.path.join(args.export, "linux", "DRENOVAR.pck"), "DRENOVAR/DRENOVAR.pck")
            z.writestr(info("DRENOVAR/README.txt", stat.S_IFREG | 0o644), readme("Linux x86_64", args))
        made.append(linux)

    if wanted("macos"):
        mac = os.path.join(args.dist, "DRENOVAR-macOS-Universal.zip")
        with zipfile.ZipFile(os.path.join(args.export, "macos", "DRENOVAR.zip")) as source, zipfile.ZipFile(mac, "w") as z:
            names = source.namelist()
            if not any(n.startswith("DRENOVAR.app/Contents/MacOS/") for n in names):
                raise SystemExit("macOS export has no DRENOVAR.app/Contents/MacOS: " + ", ".join(names[:10]))
            for entry in source.infolist():
                z.writestr(entry, source.read(entry.filename))   # same name, mode, symlink flag and bytes
            z.writestr(info("README.txt", stat.S_IFREG | 0o644),
                       readme("macOS 11 or later (Apple Silicon and Intel)", args, "\n  Cmd+Ctrl+F         full screen on a Mac"))
        made.append(mac)

    with open(os.path.join(args.dist, "SHA256.txt"), "w") as out:
        for path in made:
            out.write("%s  %s\n" % (sha256(path), os.path.basename(path)))
        out.write("commit %s\nversion %s build %s\n" % (args.commit, args.version, args.build))
    with open(os.path.join(args.dist, "README-RU.txt"), "w") as out:
        out.write("DRENOVAR %s (сборка %s) для Windows, macOS и Linux. Коммит %s.\n" % (args.version, args.build, args.commit))
    for path in made:
        print("PACKED %s %.1f MB" % (os.path.basename(path), os.path.getsize(path) / 1048576))


if __name__ == "__main__":
    main()
