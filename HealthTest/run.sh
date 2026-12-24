#!/bin/zsh
set -uo pipefail
cd "$(dirname "$0")/.."
OUT=/tmp/healthtest; mkdir -p build; rm -rf $OUT; mkdir -p $OUT
(brew install xcodegen > $OUT/brew.txt 2>&1) &
APP=build/sim/Build/Products/Debug-iphonesimulator/GymForge.app
# Ad hoc signed, so the Health permission is in the app as it is on an iPhone.
xcodebuild -project GymForge.xcodeproj -scheme GymForge -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/sim CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual CODE_SIGNING_ALLOWED=YES ONLY_ACTIVE_ARCH=YES ARCHS=arm64 build > build/sim-build.log 2>&1 \
  || { grep -E "error:" build/sim-build.log | sort -u | head -40; exit 1; }
echo "built"
codesign -d --entitlements - "$APP" 2>/dev/null | head -5
wait
(cd HealthTest && xcodegen generate)
DEVICE=$(xcrun simctl list devices available -j | python3 -c '
import json, sys, re
best = None
for runtime, devices in json.load(sys.stdin)["devices"].items():
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not m: continue
    for d in devices:
        if d["name"] in ("iPhone 17 Pro", "iPhone 16 Pro"):
            key = (int(m[1]), int(m[2]), d["name"])
            if best is None or key > best[0]: best = (key, d["udid"])
print(best[1]); print(best[0], file=sys.stderr)')
: > $OUT/log.txt; chmod 666 $OUT/log.txt
xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b > /dev/null
xcrun simctl install "$DEVICE" "$APP" || exit 1
xcodebuild test -project HealthTest/HealthTest.xcodeproj -scheme HealthUITests -destination "id=$DEVICE" -derivedDataPath build/uitest \
  -parallel-testing-enabled NO > build/uitest.log 2>&1
grep -E "error:|Test Case.*(passed|failed)|TEST " build/uitest.log | head -30
echo "---- log"; cat $OUT/log.txt
echo "---- host"; xcrun simctl spawn "$DEVICE" log show --last 10m --style compact --predicate 'process == "Host"' 2>/dev/null | grep -i "terminating\|exception\|reason\|error" | head -12
xcrun simctl spawn "$DEVICE" log show --last 10m --style compact --predicate 'process == "GymForge" AND (subsystem CONTAINS[c] "health" OR eventMessage CONTAINS[c] "healthkit")' 2>/dev/null \
  | grep -i "error\|entitle\|background" | tail -60 > $OUT/system.txt
tail -30 $OUT/system.txt
