#!/bin/bash
# accounts-step.sh <install dir> <out dir> <step> [extra autopilot args]: one autopilot step of the PC
# accounts (pc_accounts_audit.gd) on one install (its own user data), software OpenGL under xvfb,
# against the local accounts server (QA mailbox). Shared ids: ${QA_IDS:-/tmp/drenovar-qa-ids.json}.
INSTALL=$1; OUT=$2; STEP=$3; shift 3
rm -rf "$OUT"; mkdir -p "$OUT" "$INSTALL"
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE/../../project"
XDG_DATA_HOME="$INSTALL" DRENOVAR_PC=1 DRENOVAR_LANGUAGE=${LANG_QA:-en} timeout 1500 xvfb-run -a -s "-screen 0 1280x720x24" \
  ${GODOT:-godot} --rendering-driver ${DRIVER:-opengl3} --resolution 1280x720 --path . -- \
  --server=http://127.0.0.1:8419 --hosted --autoplay=accounts --autoplay-step=$STEP --autoplay-out="$OUT" \
  --autoplay-ids=${QA_IDS:-/tmp/drenovar-qa-ids.json} --autoplay-email=qa.saved@example.test --autoplay-email2=qa.two@example.test \
  --autoplay-email3=qa.three@example.test --autoplay-quit "$@" > "$OUT/godot.log" 2>&1
code=$?
python3 -I -c "
import json,sys
try: d=json.load(open(sys.argv[1]+'/autoplay-accounts.json'))
except Exception as e: print('no report', e); sys.exit()
print(sys.argv[2], 'exit', sys.argv[3], 'passed', d.get('passed'), len(d.get('checks',[])), 'checks', 'failures', d.get('failures'), 'pressed_on', d.get('login_pressed_on',''))
" "$OUT" "$STEP" "$code"
