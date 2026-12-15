#!/usr/bin/env bash
# Linux, Godot matching the mobile export. Use: GODOT_BIN=godot bash qa_early_reload.sh game.pck [case ...]
set -euo pipefail
umask 077
ulimit -c 0
[[ $# -ge 1 && -f "$1" && -r "$1" ]] || { echo 'Usage: qa_early_reload.sh game.pck [case ...]' >&2; exit 2; }
pack=$(realpath -- "$1")
shift
qa=$(realpath -- "$(dirname -- "$0")/qa_early_reload.gd")
engine=$(command -v "${GODOT_BIN:-${GODOT:-godot}}") || { echo 'Set GODOT_BIN to Godot' >&2; exit 2; }
engine=$(realpath -- "$engine")
[[ $(uname -s) == Linux ]] && unshare -Urn -- true || { echo 'Linux unshare -Urn required' >&2; exit 2; }
if (( $# == 0 )); then
    set -- close-intro close-loading close-data close-bake close-fog close-impostors close-landmarks \
        close-late reload-loading reload-data reload-bake reload-fog reload-impostors reload-landmarks \
        reload-late workers vault
fi
for scenario in "$@"; do
    [[ "$scenario" =~ ^((close|reload)-(loading|data|bake|fog|impostors|landmarks|late|attached)|close-intro|workers|vault)$ ]] ||
        { echo "Unknown case: $scenario" >&2; exit 2; }
done
tmp=$(realpath -- "${TMPDIR:-/tmp}")
logs=$(mktemp -d "$tmp/early-reload-logs.XXXXXXXX")
echo "Full logs: $logs"
work=$(mktemp -d "$tmp/early-reload-profiles.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
failed=0
warnings=0
index=0
for scenario in "$@"; do
    index=$((index + 1))
    profile=$(mktemp -d "$work/drenovar-early-XXXXXXXX")
    log="$logs/$index-$scenario.log"
    echo "[$index/$#] $scenario"
    rc=0
    ( cd "$profile" && timeout -k 10s 240s unshare -Urn -- env -i PATH="$(getconf PATH)" \
        HOME="$profile" TMPDIR="$profile" XDG_DATA_HOME="$profile/data" XDG_CACHE_HOME="$profile/cache" \
        XDG_CONFIG_HOME="$profile/config" LANG=C.UTF-8 GODOT_SILENCE_ROOT_WARNING=1 DRENOVAR_EARLY_QA=1 \
        "$engine" --headless --verbose --audio-driver Dummy --main-pack "$pack" -s "$qa" -- "$scenario"
    ) >"$log" 2>&1 || rc=$?
    # Godot can log an error or leak after quit(0). Preserve all diagnostics.
    awk '!/^Loading resource: /' "$log"
    warnings=$((warnings + $(awk '/WARNING:/ {n++} END{print n+0}' "$log")))
    if ((rc != 0)) || ! grep -Fxq "QA_EARLY_PASS $scenario" "$log" ||
        grep -Eq 'ERROR:|FATAL:|^Resource still in use:|^WARNING: [0-9]+ RID|orphaned lambdas' "$log" ||
        ! awk '/^Leaked instance:/ && !/^Leaked instance: RefCounted:[0-9]+ - Reference count: 0$/ {bad=1} END{exit bad}' "$log"; then
        echo "FAIL $scenario (exit=$rc, $log)" >&2
        failed=$((failed + 1))
    else
        echo "PASS $scenario"
    fi
done
echo "$((index - failed))/$index cases passed. Warnings: $warnings. Full logs: $logs"
((failed == 0))
