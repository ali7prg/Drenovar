#!/bin/bash
# review.sh <run-dir> [step=10]: a contact sheet per take (<run-dir>/review_<take>.jpg).
R=$1; STEP=${2:-10}; HERE="$(cd "$(dirname "$0")" && pwd)"
python3 - "$R" "$STEP" "$HERE" <<'PY'
import json, subprocess, sys
r, step, here = sys.argv[1], sys.argv[2], sys.argv[3]
t = json.load(open(r + '/takes.json'))
for tk in t['takes']:
    subprocess.run([here + '/sheet.sh', r, str(tk['from']), str(tk['to']), step, '6', '%s/review_%s.jpg' % (r, tk['name']), '480'])
print('marks', [(m['label'], m['frame']) for m in t['marks']])
PY
