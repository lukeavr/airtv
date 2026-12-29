#!/bin/bash
# Runs `ScreenTests` on a simulated iPad. Small pictures of the screens end up in the log.
cd "$(dirname "$0")/.." || exit 1
# Stops a command that takes longer than the given number of seconds.
limit() { perl -e 'alarm shift; exec @ARGV or die' "$@"; }
say() { echo "$(date +%T) $*"; }

device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
groups = json.load(sys.stdin)["devices"]
print(next(d["udid"] for g in groups.values() for d in g if d["name"].startswith("iPad (") or "mini" in d["name"]))')
xcrun simctl boot "$device"

python3 -I prepare.py
which xcodegen > /dev/null || brew install xcodegen > /dev/null
xcodegen generate
(cd ../tv && limit 180 npm ci && limit 60 npm run build) > tv.log 2>&1
limit 900 xcodebuild build-for-testing -project AirTV12.xcodeproj -scheme AirTV12 -destination "id=$device" -derivedDataPath build ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO \
  > build.log 2>&1 || { grep -E 'error:' build.log | sort -u | head -60; exit 1; }
say built

node Checks/standins.mjs > standins.log 2>&1 &
node ../ios/Fixtures/tv.mjs >> tv.log 2>&1 &
limit 240 xcrun simctl bootstatus "$device" -b > /dev/null || say "slow to start"
say "device ready"
result=0
TEST_RUNNER_PICTURES="$PWD/build/pictures" TEST_RUNNER_SETTINGS="$PWD/Checks/settings.json" limit 420 xcodebuild test-without-building \
  -project AirTV12.xcodeproj -scheme AirTV12 -destination "id=$device" -derivedDataPath build > test.log 2>&1 || result=1
say "tests finished, $result"
grep -E "error:|Test Case|    t = |rash" test.log | cut -c1-220 | tail -120
limit 30 xcrun simctl io "$device" screenshot build/pictures/99-last.png > /dev/null 2>&1
tail -5 tv.log
cat "$(xcrun simctl get_app_container "$device" app.airtv.ios12 data)/Library/Application Support/events.txt"
find ~/Library/Logs/DiagnosticReports -name 'AirTV12*' 2> /dev/null | head -1 | while read -r crash; do head -c 6000 "$crash"; done

for picture in build/pictures/*.png; do
  [ -f "$picture" ] || continue
  limit 20 sips -s format jpeg -s formatOptions 45 -Z 800 "$picture" --out "${picture%.png}.jpg" > /dev/null
  echo "PICTURE $(basename "$picture") $(base64 -i "${picture%.png}.jpg" | tr -d '\n')"
done
kill $(jobs -p) 2> /dev/null
exit $result
