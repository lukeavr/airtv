#!/bin/bash
# Plays a made-up video in a simulated Apple TV. Runs on GitHub's Macs, from the ios folder.
limit() { perl -e 'alarm shift; exec @ARGV or die' "$@"; }

node Fixtures/torbox.mjs > torbox.log 2>&1 &
device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
groups = json.load(sys.stdin)["devices"]
print(next(d["udid"] for g, ds in groups.items() if "tvOS" in g for d in ds))')
[ -n "$device" ] || { xcrun simctl list; exit 1; }
xcrun simctl boot "$device"
limit 240 xcrun simctl bootstatus "$device" -b > /dev/null || echo "slow to start"
limit 60 xcrun simctl install "$device" build/tv/Build/Products/Debug-appletvsimulator/AirTV.app
SIMCTL_CHILD_AIRTV_PLAYS=1 SIMCTL_CHILD_AIRTV_TORBOX=http://localhost:9300 \
  limit 75 xcrun simctl launch --console-pty "$device" app.airtv.tv > app.log 2>&1
grep -v '^$' app.log | cut -c1-300 | tail -150
sleep 10
found=0
for report in $(find ~/Library/Logs/DiagnosticReports "$HOME/Library/Developer/CoreSimulator/Devices/$device/data/Library/Logs" -name '*AirTV*.ips' 2> /dev/null); do
  found=1
  python3 - "$report" <<'P'
import json, sys
head, body = open(sys.argv[1]).read().split("\n", 1)
r = json.loads(body)
print("CRASH", r.get("exception"), r.get("termination"), r.get("asi"))
images = r["usedImages"]
for t in r["threads"]:
    if not t.get("triggered") and "main" not in t.get("queue", "") and "mpv" not in t.get("queue", "") + t.get("name", ""): continue
    print("THREAD", t.get("name"), t.get("queue"), "CRASHED" if t.get("triggered") else "")
    for f in t["frames"][:45]:
        i = images[f["imageIndex"]]
        print("  ", i.get("name"), f.get("symbol"), f.get("symbolLocation"), f.get("sourceFile"), f.get("sourceLine"))
print("BACKTRACE", json.dumps(r.get("lastExceptionBacktrace"))[:6000])
P
done
# The note that AirTV keeps itself.
cat "$(xcrun simctl get_app_container "$device" app.airtv.tv data)/Library/Caches/AirTV/crash.txt"
kill $(jobs -p) 2> /dev/null
if [ $found = 1 ]; then echo "AirTV closed"; exit 1; fi
for name in 'chosen here' 'with subtitles' 'after a skip' 'handed over' 'handed over again'; do
  grep -qE "Event: $name, position [0-9]*[1-9][0-9.]*, playing" app.log || { echo "Did not play: $name"; exit 1; }
done
grep -q 'sample finished' app.log
