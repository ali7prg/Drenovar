#!/bin/bash
# login-sweep.sh <tag> <seconds...>: «Played before? Sign in» on a clean install at each moment; the
# local server's clock moves an hour between runs (its per-address code limit).
S=${QA_OUT:-/tmp/drenovar-qa}
TAG=$1; shift
for at in "$@"; do
  curl -s -X POST "http://127.0.0.1:8419/__qa/advance?ms=3700000" > /dev/null
  rm -rf $S/inst-L
  "$(dirname "$0")/accounts-step.sh" $S/inst-L $S/$TAG-$at fresh-login --autoplay-login-at=$at | sed "s/^/at=$at /"
  grep -E "did not press|pointer is over|email window says" $S/$TAG-$at/godot.log | head -2
done
echo SWEEP_DONE
