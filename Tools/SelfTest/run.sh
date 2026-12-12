#!/bin/zsh
# Runs a script of steps in the test copy on a fresh copy of a test project.
#
#     run.sh PROJECT NAME "step;step;..."
#
# PROJECT is a folder in Projects (Actions, Blank, Mask, Style, Text) or a
# path to any .twine package, which is copied first so the original is never
# touched. Screenshots asked for with "shot X" land in $OUT/NAME/X.png and the
# log in $OUT/NAME.log, where OUT is $TWINE_TEST_OUT or a folder in $TMPDIR.
# Prints the state after every step.
HERE="$(cd "$(dirname "$0")" && pwd)"
# TWINE_TEST_NAME names another test copy (see make-test-app.sh), which
# is then the only one this run opens or asks to quit.
N=${TWINE_TEST_NAME:-"Twine""Test"}
ID=com.nidhin.twine.selftest${TWINE_TEST_NAME:+.${TWINE_TEST_NAME:l}}
APP="$HERE/../../build/$N.app"
OUTROOT=${TWINE_TEST_OUT:-${TMPDIR%/}/twine-selftest}
PROJECT=$1; NAME=$2
# Without a name the run's folder would be the whole output folder, and the
# step below would move all of it to the Bin.
if [[ -z $PROJECT || -z $NAME ]]; then
    echo 'Usage: run.sh PROJECT NAME "step;step;..."'
    exit 1
fi
[[ -d $PROJECT ]] && SRC=$PROJECT || SRC=$HERE/Projects/$PROJECT.twine
FILE=$(basename $SRC)
OUT=$OUTROOT/$NAME; LOG=$OUTROOT/$NAME.log
# Asked to quit, so an open project saves first; forced only if it will not.
if pgrep -x "$N" >/dev/null; then
    osascript -e "quit app id \"$ID\"" >/dev/null 2>&1
    for _ in {1..30}; do pgrep -x "$N" >/dev/null || break; sleep 0.5; done
    pkill -x "$N"
fi
sleep 1
# Each run's copy of the project lives in the run's own folder, so no run
# can overwrite another's, which someone may have gone on working in (a
# run once wiped a project the user had been using in the test copy). An
# earlier run of the same name goes to the Bin, never deleted outright.
mkdir -p $OUTROOT
if [[ -e $OUT ]]; then mv $OUT ~/.Trash/"twine-selftest-$NAME-$(date +%Y%m%d-%H%M%S)"; fi
mkdir -p $OUT
cp -R $SRC $OUT/$FILE
# The test copy keeps its projects in a folder of its own, never the one in use.
CREATIONS=${TWINE_TEST_CREATIONS:-$OUTROOT/Creations}; mkdir -p "$CREATIONS"
(TWINE_CREATIONS="$CREATIONS" TWINE_SHOTS=$OUT TWINE_SELFTEST="$3" "$APP/Contents/MacOS/$N" > $LOG 2>&1 &)
sleep 1.5; open -g -a "$APP" $OUT/$FILE
W=""
for i in {1..900}; do
  if [[ -z $W ]]; then
    P=$(pgrep -x "$N")
    # The app's one window, whatever its title (the showing tab's name): the
    # largest ordinary window the test copy has.
    [[ -n $P ]] && W=$(swift -e "import CoreGraphics; let l = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as! [[String:Any]]; var best = (0.0, 0); for w in l where (w[\"kCGWindowOwnerPID\"] as? Int) == $P && (w[\"kCGWindowLayer\"] as? Int) == 0 { let b = w[\"kCGWindowBounds\"] as? [String: Double] ?? [:]; let area = (b[\"Width\"] ?? 0) * (b[\"Height\"] ?? 0); if area > best.0, area > 200000 { best = (area, w[\"kCGWindowNumber\"] as? Int ?? 0) } }; if best.1 != 0 { print(best.1) }" 2>/dev/null | head -1)
  fi
  for s in $(grep '^SHOT ' $LOG 2>/dev/null | awk '{print $2}'); do
    if [[ ! -f $OUT/$s.png && -n $W ]]; then screencapture -x -o -l $W $OUT/tmp.png && mv $OUT/tmp.png $OUT/$s.png; fi
  done
  grep -q '^done' $LOG && break
  sleep 0.1
done
grep -E "^(after|done|unknown)" $LOG | cut -c1-330
