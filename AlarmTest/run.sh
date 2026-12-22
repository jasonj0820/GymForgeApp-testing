#!/bin/zsh
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p build; rm -rf /tmp/alarmtest; mkdir -p /tmp/alarmtest; touch /tmp/alarmtest/log.txt; chmod 666 /tmp/alarmtest/log.txt
(brew install xcodegen > /tmp/alarmtest/brew.txt 2>&1) &
xcodebuild -project GymForge.xcodeproj -scheme GymForge -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/sim CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES ARCHS=arm64 build > build/sim-build.log 2>&1
APP=build/sim/Build/Products/Debug-iphonesimulator/GymForge.app
if [[ ! -d "$APP" ]] || grep -q "BUILD FAILED" build/sim-build.log; then grep -E "error:" build/sim-build.log | head -30; exit 1; fi
wait
DEVICE=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
best = None
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if "iOS" not in runtime: continue
    for d in devices:
        if not d["name"].startswith("iPhone"): continue
        key = (runtime, d["name"].endswith("Pro"), d["name"])
        if best is None or key > best[0]: best = (key, d["udid"], d["name"])
print(best[1] if best else "")')
xcrun simctl list devices | grep "$DEVICE"
xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b > /dev/null
xcrun simctl install "$DEVICE" "$APP" || exit 1
(cd AlarmTest && xcodegen generate)
xcodebuild test -project AlarmTest/AlarmTest.xcodeproj -scheme AlarmUITests -destination "id=$DEVICE" -derivedDataPath build/uitest \
  -parallel-testing-enabled NO > build/uitest.log 2>&1
grep -E "error:|Test Case|TEST " build/uitest.log | head -60
echo "---- log"; cat /tmp/alarmtest/log.txt
xcrun simctl spawn "$DEVICE" log show --last 15m --style compact --predicate 'subsystem CONTAINS[c] "alarmkit" OR process == "mobiletimerd"' 2>/dev/null | grep -i "gymforge\|error\|alert" | tail -300 > /tmp/alarmtest/system.txt
