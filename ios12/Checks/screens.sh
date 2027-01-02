#!/bin/bash
# Runs `ScreenTests` on a simulated iPad with the iOS that the Mac came with, and then the ordinary screens on one with iOS 15. Small pictures of the screens end up in the log.
cd "$(dirname "$0")/.." || exit 1
# Stops a command that takes longer than the given number of seconds.
limit() { perl -e 'alarm shift; exec @ARGV or die' "$@"; }
say() { echo "$(date +%T) $*"; }

new=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
groups = json.load(sys.stdin)["devices"]
name, device = next((name, d) for name, g in groups.items() if "iOS-18" in name for d in g if d["name"].startswith("iPad (") or d["name"].startswith("iPad mini"))
print(device["udid"])
print("Using", device["name"], name, file=sys.stderr)')

python3 -I prepare.py
which xcodegen > /dev/null || brew install xcodegen > /dev/null
xcodegen generate
(cd ../tv && limit 180 npm ci && limit 60 npm run build) > tv.log 2>&1
limit 900 xcodebuild build-for-testing -project AirTV12.xcodeproj -scheme AirTV12 -destination "id=$new" -derivedDataPath build ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY=- \
  > build.log 2>&1 || { grep -E 'error:' build.log | sort -u | head -60; exit 1; }
say built

node Checks/standins.mjs > standins.log 2>&1 &

# The memory after the first videos of a launch and after the last. Without a leak they are about the same.
check_memory() { python3 - "$1" << 'END'
import re, sys
found = [int(n) for n in re.findall(r"engine stopped in .*memory (\d+) MB", open(sys.argv[1]).read())]
print("Memory after each video:", found)
last = found[-14:]
if len(last) < 12: sys.exit("FAILED: too few videos were closed")
if min(last[-3:]) > max(last[1:4]) + 80: sys.exit("FAILED: memory grows with each video")
END
}

use() {
device=$1
result=0
rm -rf build/pictures test.log
touch build/started
# Each iPad gets a TV of its own, which starts afresh.
node ../ios/Fixtures/tv.mjs > tv.log 2>&1 &
tv=$!
limit 240 xcrun simctl bootstatus "$device" -b > /dev/null || say "slow to start"
say "device ready"
TEST_RUNNER_PICTURES="$PWD/build/pictures" TEST_RUNNER_SETTINGS="$PWD/Checks/settings.json" limit $3 xcodebuild test-without-building \
  -project AirTV12.xcodeproj -scheme AirTV12 -destination "id=$device" -derivedDataPath build $(for name in $4; do echo "-only-testing:ScreenTests/ScreenTests/$name"; done) > test.log 2>&1 || result=1
say "tests finished, $result"
grep -q "Test Case" test.log || tail -30 test.log | cut -c1-400
grep -E "error:|Test Case|Synthesize|: Tap |rash" test.log | cut -c1-200 | tail -300
grep -E "^Test Case.*(passed|failed)|: error:" test.log
limit 30 xcrun simctl io "$device" screenshot build/pictures/99-last.png > /dev/null 2>&1
head -12 tv.log | cut -c1-300
events="$(xcrun simctl get_app_container "$device" app.airtv.ios12 data)/Library/Application Support/events.txt"
cat "$events"
[ -n "$4" ] || check_memory "$events" || result=1
find ~/Library/Logs/DiagnosticReports -name 'AirTV12*' -newer build/started 2> /dev/null > crashes.txt
if [ -s crashes.txt ]; then
  echo "FAILED: the app crashed $(wc -l < crashes.txt) times"
  # What the first two crashes were, with the calls of the thread that crashed.
  head -2 crashes.txt | while read -r crash; do python3 -I - "$crash" << 'END'; done
import json, sys
report = json.loads(open(sys.argv[1]).read().split("\n", 1)[1])
print("CRASH", report.get("exception"), report.get("asi"), report.get("lastExceptionBacktrace") and "an exception was raised")
images = report["usedImages"]
threads = [report.get("lastExceptionBacktrace") or [], report["threads"][report.get("faultingThread", 0)]["frames"], report["threads"][0]["frames"]]
for frames in threads:
    print("--")
    for frame in frames[:30]: print("  ", images[frame["imageIndex"]].get("name"), frame.get("symbol"), frame.get("symbolLocation"), frame["imageOffset"])
END
  result=1
fi

for picture in build/pictures/*.png; do
  [ -f "$picture" ] || continue
  limit 20 sips -s format jpeg -s formatOptions 45 -Z 800 "$picture" --out "${picture%.png}.jpg" > /dev/null
  echo "PICTURE $2-$(basename "$picture") $(base64 -i "${picture%.png}.jpg" | tr -d '\n')"
done
xcrun simctl shutdown "$device"
kill $tv; wait $tv
echo "RESULT of $2: $result"
return $result
}

all=0
use "$new" new 1500 || all=1
# The iPad Air 2 is the closest to the first iPad Air that iOS 15 has, and Xcode 16.4 can simulate nothing older. Videos cannot be
# played there: the Mac's own OpenGL (libCoreVMClient) crashes there as soon as VLC draws.
say "getting iOS 15.5"
sudo xcodes runtimes install "iOS 15.5" 2>&1 | tail -2
old=$(xcrun simctl create "Old iPad" "iPad Air 2" "iOS15.5") || say "FAILED: there is no iOS 15.5"
export TEST_RUNNER_NO_VIDEO=1
{ [ -n "$old" ] && use "$old" 15 600 "test1Everything test8Marks"; } || all=1
kill $(jobs -p) 2> /dev/null
exit $all
