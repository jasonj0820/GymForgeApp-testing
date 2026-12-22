#!/bin/zsh
set -uo pipefail
cd "$(dirname "$0")/.."
OUT=/tmp/alarmtest; mkdir -p build; rm -rf $OUT; mkdir -p $OUT
(brew install xcodegen > $OUT/brew.txt 2>&1) &
APP=build/sim/Build/Products/Debug-iphonesimulator/GymForge.app
# Signed like Xcode does for a simulator, so the keychain and the buttons work as on an iPhone; without signing if that fails.
for SIGN in YES NO; do
  xcodebuild -project GymForge.xcodeproj -scheme GymForge -configuration Debug -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath build/sim CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual CODE_SIGNING_ALLOWED=$SIGN ONLY_ACTIVE_ARCH=YES ARCHS=arm64 build > build/sim-build.log 2>&1
  if [[ $? == 0 && -d "$APP" ]]; then echo "built, signed: $SIGN"; break; fi
  grep -E "error:" build/sim-build.log | sort -u | head -20
  [[ $SIGN == NO ]] && exit 1
done
wait
(cd AlarmTest && xcodegen generate)
xcrun simctl list devices available -j | python3 -c '
import json, sys, re
pick = {}
for runtime, devices in json.load(sys.stdin)["devices"].items():
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not m or (int(m[1]), int(m[2])) < (26, 1): continue
    for d in devices:
        if d["name"] == "iPhone 17 Pro": pick[(int(m[1]), int(m[2]))] = d["udid"]
versions = sorted(pick)
for v in ([versions[0], versions[-1]] if len(versions) > 1 else versions): print("%d.%d %s" % (v[0], v[1], pick[v]))' > build/devices.txt
cat build/devices.txt
while read VERSION DEVICE; do
  echo "=================== iOS $VERSION"
  : > $OUT/log.txt; chmod 666 $OUT/log.txt
  xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b > /dev/null
  xcrun simctl install "$DEVICE" "$APP" || continue
  xcodebuild test -project AlarmTest/AlarmTest.xcodeproj -scheme AlarmUITests -destination "id=$DEVICE" -derivedDataPath build/uitest \
    -parallel-testing-enabled NO < /dev/null > build/uitest-$VERSION.log 2>&1
  grep -E "error:|Test Case.*(passed|failed)|TEST " build/uitest-$VERSION.log | head -60
  echo "---- log"; cat $OUT/log.txt
  xcrun simctl spawn "$DEVICE" log show --last 20m --style compact --predicate 'subsystem CONTAINS[c] "alarmkit" OR process == "mobiletimerd" OR eventMessage CONTAINS "TimerAlarmIntent"' < /dev/null 2>/dev/null \
    | grep -i "gymforge\|error\|TimerAlarmIntent" | tail -300 > $OUT/system.txt
  mkdir -p $OUT/ios-$VERSION; find $OUT -maxdepth 1 -type f ! -name brew.txt -exec mv {} $OUT/ios-$VERSION/ \;
  xcrun simctl shutdown "$DEVICE"
done < build/devices.txt
