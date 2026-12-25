#!/bin/bash
# Uses the app on a simulated iPad and iPhone, with stand-ins for TorBox and the TV. Runs on GitHub's Macs, from the ios folder.
mkdir -p build/pictures
result=0

say() { echo "$(date +%T) $*"; }
# Stops a command that takes longer than the given number of seconds.
limit() { perl -e 'alarm shift; exec @ARGV or die' "$@"; }

node Fixtures/torbox.mjs > torbox.log 2>&1 &
(cd ../tv && limit 180 npm ci && limit 60 npm run build) > tv.log 2>&1
node Fixtures/tv.mjs >> tv.log 2>&1 &

for name in iPad iPhone; do
  device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
groups = json.load(sys.stdin)["devices"]
print(next(d["udid"] for g in groups.values() for d in g if sys.argv[1] in d["name"]))' "$name")
  say "$name: starting"
  xcrun simctl boot "$device"
  limit 240 xcrun simctl bootstatus "$device" -b > /dev/null || say "$name: slow to start"
  if [ "$name" = iPhone ]; then xcrun simctl ui "$device" appearance dark; fi
  say "$name: ready"
  TEST_RUNNER_PICTURES="$PWD/build/pictures/$name" limit 420 xcodebuild test-without-building \
    -project AirTV.xcodeproj -scheme AirTV -destination "id=$device" -derivedDataPath build/simulator \
    -clonedSourcePackagesDirPath build/packages -test-timeouts-enabled YES -maximum-test-execution-time-allowance 150 \
    > "test-$name.log" 2>&1 || result=1
  say "$name: finished"
  grep -E "error:|Test Case|Event:|Executed|    t = " "test-$name.log" | cut -c1-250
  tail -5 "test-$name.log" | cut -c1-250
  uptime
  if [ -f "build/pictures/$name-player.png" ]; then
    limit 20 sips -s format bmp "build/pictures/$name-player.png" --out build/player.bmp > /dev/null
    python3 ../scripts/check-picture.py build/player.bmp || result=1
  fi
  limit 30 xcrun simctl shutdown "$device"
done

tail -20 tv.log

# Small copies in the log, so that they can be looked at without downloading anything. The videos are made up.
cd build/pictures || exit 1
for picture in *.png; do
  [ -f "$picture" ] || continue
  limit 20 sips -s format jpeg -s formatOptions 45 -Z 900 "$picture" --out "${picture%.png}.jpg" > /dev/null
  echo "PICTURE $picture $(base64 -i "${picture%.png}.jpg" | tr -d '\n')"
done
# Ends the stand-ins too.
kill $(jobs -p) 2> /dev/null
exit $result
