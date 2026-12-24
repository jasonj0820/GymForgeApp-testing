#!/bin/zsh
set -uo pipefail
cd "$(dirname "$0")/.."
OUT=/tmp/movetest; rm -rf $OUT; mkdir -p $OUT
for DIR in old .; do
  python3 MoveTest/patch.py $DIR || exit 1
  (cd $DIR && mkdir -p build && xcodebuild -project GymForge.xcodeproj -scheme GymForge -configuration Debug -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath build/sim CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual CODE_SIGNING_ALLOWED=YES ONLY_ACTIVE_ARCH=YES ARCHS=arm64 build > build/sim-build.log 2>&1) \
    || { echo "$DIR didn't build"; grep -E "error:" $DIR/build/sim-build.log | sort -u | head -20; exit 1; }
  echo "built $DIR"
done
DEVICE=$(xcrun simctl list devices available -j | python3 -c '
import json, sys, re
best = None
for runtime, devices in json.load(sys.stdin)["devices"].items():
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    for d in devices if m else []:
        if d["name"].startswith("iPhone"):
            key = (int(m[1]), int(m[2]), d["name"])
            if best is None or key > best[0]: best = (key, d["udid"])
print(best[1])')
: > $OUT/log.txt; chmod 777 $OUT; chmod 666 $OUT/log.txt
xcrun simctl boot "$DEVICE"; xcrun simctl bootstatus "$DEVICE" -b > /dev/null
go() {   # bundle, what
  local before=$(grep -c "^done" $OUT/log.txt)
  xcrun simctl launch "$DEVICE" "$1" -movetest "$2" > /dev/null
  for i in {1..60}; do [[ $(grep -c "^done" $OUT/log.txt) -gt $before ]] && break; sleep 1; done
  sleep 4   # saved in the background
  xcrun simctl terminate "$DEVICE" "$1"
}
xcrun simctl install "$DEVICE" old/build/sim/Build/Products/Debug-iphonesimulator/GymForge.app
xcrun simctl install "$DEVICE" build/sim/Build/Products/Debug-iphonesimulator/GymForge.app
go com.jason.gymforge export
go com.jasonj0820.splitday import
go com.jasonj0820.splitday look
xcrun simctl uninstall "$DEVICE" com.jason.gymforge
go com.jasonj0820.splitday look
cat $OUT/log.txt
grep -q "FAILED\|MISSING\|UNREADABLE\|NOT TICKED\|OPENED WITH" $OUT/log.txt && exit 1
[[ $(grep -c "^done" $OUT/log.txt) == 4 ]]
