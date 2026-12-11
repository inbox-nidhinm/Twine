#!/bin/zsh
# Builds the app and makes the separate test copy, build/TwineTest.app, with
# its own bundle id (com.nidhin.twine.selftest), so tests never touch the
# copy of the app in use. Usage: make-test-app.sh [debug|release]
#
# TWINE_TEST_NAME=Other names the copy (build/Other.app, with the id
# com.nidhin.twine.selftest.other), for a session that tests while another
# session's test copy is open: run.sh and profile.sh take the same name and
# then leave TwineTest alone.
cd "$(dirname "$0")/../.."
# The build's own word is kept: read through a filter alone, a failed build
# went unseen and the app from the build before was made into the test copy,
# so a test ran old code and looked like a pass.
out=$(TWINE_SELFTEST_BUILD=1 ./make-app.sh ${1:-debug} 2>&1)
built=$?
echo "$out" | grep -E "error:|warning:|built|driver|failed" | tail -5
if (( built != 0 )); then
    echo "The build failed, so the test copy was not made."
    exit 1
fi
N=${TWINE_TEST_NAME:-"Twine""Test"}
ID=com.nidhin.twine.selftest${TWINE_TEST_NAME:+.${TWINE_TEST_NAME:l}}
rm -rf build/$N.app && cp -R build/Twine.app build/$N.app
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID" -c "Set :CFBundleName $N" \
    -c "Set :CFBundleExecutable $N" build/$N.app/Contents/Info.plist
mv build/$N.app/Contents/MacOS/Twine build/$N.app/Contents/MacOS/$N
# A copy under a name of its own starts with the usual test copy's
# settings, so it opens as that one does (no onboarding in the way).
if [[ -n $TWINE_TEST_NAME ]] && ! defaults read $ID >/dev/null 2>&1; then
    defaults export com.nidhin.twine.selftest - 2>/dev/null | defaults import $ID - 2>/dev/null
fi
# Signed with the hardened runtime, as the app is, and allowed to be
# inspected, so sample (profile.sh) can read it.
if ! codesign --force --deep --sign - --options runtime --entitlements Tools/SelfTest/TwineTest.entitlements build/$N.app 2>/dev/null; then
    echo "Signing the test copy failed."
    exit 1
fi
