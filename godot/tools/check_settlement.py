#!/usr/bin/env python3
"""Replay the I–V client checks without a player account.

Run after importing the Godot project. Profiles are disposable. Use the
same process pair (with a shared temporary profile) for the restart case.
An installed server is optional and is never discovered or started here.
"""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

TOOLS = Path(__file__).resolve().parent
PROJECT = TOOLS.parent / "project"
GROUPS = {
    "water": (
        "settlement_water", "settlement_outlet", "settlement_shores", "settlement_rapids",
        "settlement_trunks", "settlement_trunks:legacy", "settlement_load_cancel", "river_1035",
    ),
    "town": (
        "architecture", "building_looks", "building_looks:restart", "city_walls",
        "town_plan", "town_plan_cache", "ground_links", "townsfolk_access", "townsfolk",
        "gate_fit", "hall_preview", "upgrade_preview", "runtime", "settlement_preload", "settlement_catalog",
        "settlement_materials", "settlement_shadows",
        "wall_styles", "town_cleanup", "building_pads", "city_works", "alt_approaches",
    ),
    "forest": (
        "fog_1035", "settlement_fog", "forest_wall_route_1035", "forest_wall_route_1035:solids",
        "forest_canopy", "trees_1035", "trees_1035:oldmap", "settlement_verges",
        "settlement_landmarks", "forest_continuity", "forest_rebuild:early", "forest_rebuild:late", "forest_rebuild:retire",
        "edge_lifetime_1036:quit-noise", "edge_lifetime_1036:quit-grid",
        "edge_lifetime_1036:normal", "settlement_route",
    ),
    "actors": ("no_city_patrols", "hunt", "gait_1030", "anim_1028", "grave_clock", "grave_prewarm"),
    "display": ("settlement_pc", "settlement_mobile", "settlement_hud:ru", "settlement_hud:en"),
}
ARGS = {
    "building_looks:restart": ["--restart"],
    "city_walls": ["--server=http://127.0.0.1:9"],
    "upgrade_preview": ["--server=http://127.0.0.1:9"],
    "runtime": ["--server=http://127.0.0.1:9"],
    "ground_links": ["--stress"],
    "gate_fit": ["--stress"],
    "settlement_materials": ["--require-late"],
    "settlement_trunks:legacy": ["--legacy"],
    "forest_wall_route_1035:solids": ["--solids"],
    "forest_canopy": ["--verify-kit"],
    "trees_1035:oldmap": ["--qa-map-1035"],
    "gait_1030": ["--only=city_stop"],
    "anim_1028": ["--only=tenerys,route,trail,exit,wolf"],
    "settlement_mobile": ["--mobile-defaults", "--round-trip"],
}
FIXED = {
    "wall_styles", "city_walls", "forest_rebuild", "building_pads", "hall_preview", "upgrade_preview",
    "river_1035", "fog_1035", "trees_1035", "settlement_route", "settlement_verges",
    "gait_1030", "anim_1028", "settlement_pc", "settlement_mobile", "settlement_hud",
}
# Serialize the dummy renderer's resource commands for jobs that load
# meshes while the main thread creates materials. Its RID store is not
# thread-safe in Godot 4.6.3. In-game profiling uses normal game settings.
STREAMING = {
    "anim_1028", "architecture", "river_1035", "trees_1035", "forest_rebuild", "city_walls", "upgrade_preview", "townsfolk", "townsfolk_access",
    "settlement_catalog", "building_pads", "runtime", "settlement_preload",
}
# A GDScript exception can return status zero, even when the check never ran.
FAIL = re.compile(r"^(?:SCRIPT ERROR:|ERROR:|FAIL\b|FAILED\b|\s+FAIL\s)|\b(?:failed|failures|errors)=[1-9]", re.M)


def run(case, args, profiles):
    name, _, mode = case.partition(":")
    label = case.replace(":", "-")
    script = PROJECT / f"qa_{name}.gd"
    if not script.is_file():
        script = TOOLS / script.name
    if not script.is_file():
        raise FileNotFoundError(script)
    home = profiles / ("building_looks" if mode == "restart" else label)
    home.mkdir(exist_ok=True)
    env = os.environ.copy()
    for key in ("DRENOVAR_PC", "DRENOVAR_PC_GRAPHICS", "DRENOVAR_SERVER"):
        env.pop(key, None)
    env.update(XDG_DATA_HOME=str(home), APPDATA=str(home), DRENOVAR_LANGUAGE="en" if mode == "en" else "ru")
    if sys.platform == "darwin":
        env["HOME"] = str(home)
    options = ["--headless", "--audio-driver", "Dummy"]
    if name.startswith("forest_") or name in FIXED:
        options += ["--fixed-fps", "30"]
    if name in STREAMING:
        options += ["--render-thread", "separate"]
        if name not in FIXED:
            options += ["--max-fps", "90"]
    if name in ("settlement_pc", "settlement_hud", "forest_continuity", "forest_rebuild"):
        env.update(DRENOVAR_PC="1", DRENOVAR_PC_GRAPHICS="balanced")
        options += ["--rendering-method", "forward_plus"]
    if name == "settlement_mobile":
        options += ["--rendering-method", "mobile"]
    user_args = list(ARGS.get(case, ()))
    if name in ("edge_lifetime_1036", "forest_rebuild"):
        user_args.append("--" + mode)
    if name in ("settlement_pc", "settlement_mobile", "settlement_hud", "settlement_route", "forest_continuity", "forest_rebuild"):
        dest = args.out / label
        dest.mkdir(exist_ok=True)
        user_args.append("--out=" + str(dest))
    if name == "move_building":
        user_args.append(f"--server=http://127.0.0.1:{args.move_port}")
        if args.v92_no_defence:
            user_args.append("--v92-no-defence")
    cmd = [args.godot, *options, "--path", str(PROJECT), "--script", str(script)]
    if user_args:
        cmd.extend(["--", *user_args])
    path = args.out / f"{label}.log"
    start = time.monotonic()
    print(f"Running {case}", flush=True)
    with path.open("wb") as log:
        try:
            code = subprocess.run(cmd, cwd=PROJECT, env=env, timeout=args.timeout, stdout=log, stderr=subprocess.STDOUT).returncode
        except subprocess.TimeoutExpired:
            code = 124
    text = path.read_text(encoding="utf-8", errors="replace")
    ok = code == 0 and not FAIL.search(text) and "Godot Engine" in text
    warnings = sum(line.startswith("WARNING:") for line in text.splitlines())
    print(f"{'PASS' if ok else 'FAIL'} {label}  warnings={warnings}  {path.name}", flush=True)
    return dict(case=case, passed=ok, exit_code=code, warnings=warnings, log=path.name,
                seconds=round(time.monotonic() - start, 2), options=options, user_args=user_args)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("groups", nargs="+", choices=[*GROUPS, "all"])
    parser.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--timeout", type=int, default=1200, help="Seconds per check")
    parser.add_argument("--move-port", type=int, help="Also test building moves on a disposable local realm")
    parser.add_argument("--v92-no-defence", action="store_true", help="Expect the move-only server projection")
    args = parser.parse_args()
    if args.v92_no_defence and not args.move_port:
        parser.error("--v92-no-defence requires --move-port")
    if args.move_port is not None and not 1 <= args.move_port <= 65535:
        parser.error("invalid loopback port")
    args.out = args.out.resolve()
    args.out.mkdir(parents=True, exist_ok=True)
    version = subprocess.check_output([args.godot, "--version"], text=True).strip()
    groups = GROUPS if "all" in args.groups else dict.fromkeys(args.groups)
    cases = [case for group in groups for case in GROUPS[group]]
    if args.move_port:
        cases.append("move_building")
    summary = {"godot": version, "cases": []}
    with tempfile.TemporaryDirectory(prefix="drenovar-settlement-") as folder:
        for case in cases:
            summary["cases"].append(run(case, args, Path(folder)))
            (args.out / "results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    passed = sum(row["passed"] for row in summary["cases"])
    print(f"{passed}/{len(cases)} passed")
    return int(passed != len(cases))


if __name__ == "__main__":
    sys.exit(main())
