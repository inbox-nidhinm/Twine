#!/bin/zsh
# Samples the test copy's threads while a run.sh script plays, then ranks the
# app's own functions on the main thread by time.
#
#     profile.sh PROJECT NAME "steps" DELAY SECONDS
#
# Starts sampling DELAY seconds after launch, for SECONDS. Writes
# $OUT/NAME.sample.txt and prints the ranking.
HERE="$(cd "$(dirname "$0")" && pwd)"
OUTROOT=${TWINE_TEST_OUT:-${TMPDIR%/}/twine-selftest}
N=${TWINE_TEST_NAME:-"Twine""Test"}
# run.sh asks a test copy already open to quit, so it saves, before forcing
# it. (This used to kill it outright first, with no save.)
$HERE/run.sh $1 $2 "$3" >/dev/null 2>&1 &
sleep 4
for i in {1..60}; do P=$(pgrep -x "$N"); [[ -n $P ]] && break; sleep 0.5; done
sleep $4
sample $P $5 -mayDie -file $OUTROOT/$2.sample.txt >/dev/null 2>&1
wait
grep PERF $OUTROOT/$2.log
python3 $HERE/hot.py $OUTROOT/$2.sample.txt $N | head -40
