#!/bin/bash
# route.sh <install dir> <out dir> <route> [extra]: the autopilot's main route (full) or restart on the
# test realm (godot/tools/qa-v6-1022-server.mjs on port 8801), headless like the tester's Wine run.
INSTALL=$1; OUT=$2; ROUTE=$3; shift 3
rm -rf "$OUT"; mkdir -p "$OUT" "$INSTALL"
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE/../../project"
XDG_DATA_HOME="$INSTALL" DRENOVAR_PC=1 DRENOVAR_LANGUAGE=${LANG_QA:-en} timeout 2400 \
  ${GODOT:-godot} --headless --path . -- \
  --server=http://127.0.0.1:8801 --autoplay=$ROUTE --autoplay-out="$OUT" --autoplay-quit --autoplay-fast "$@" > "$OUT/godot.log" 2>&1
code=$?
python3 -I -c "
import json,sys
try: d=json.load(open(sys.argv[1]+'/autoplay-'+sys.argv[2]+'.json'))
except Exception as e: print('no report', e); sys.exit()
print(sys.argv[2], 'exit', sys.argv[3], 'passed', d.get('passed'), '%d/%d' % (sum(1 for c in d.get('checks',[]) if c['ok']), len(d.get('checks',[]))), 'failures', d.get('failures'), 'seconds', d.get('seconds'))
" "$OUT" "$ROUTE" "$code"
