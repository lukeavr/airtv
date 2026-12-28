#!/bin/bash
# Uses the app on a simulated iPad and iPhone, with stand-ins for TorBox and the TV. Runs on GitHub's Macs, from the ios folder.
#
# A Mac that runs out of memory hangs, and GitHub then loses the log and keeps the next build waiting. So only what a test needs is
# running, each test has its own time limit, and everything is stopped when the Mac gets too full or the whole run takes too long.
#
# simulator-tests.sh prepare iPad gets the iPad ready, before the app is built.
# simulator-tests.sh [iPad|iPhone ...] runs only those. TESTS="testTV" runs only that test.
mkdir -p build/pictures
result=0
which="${*: -1}"
devices=("$@")
[ ${#devices[@]} -gt 0 ] || devices=(iPad iPhone)
tests=${TESTS:-$(sed -n 's/.*func \(test[A-Za-z]*\)().*/\1/p' UITests/AppTests.swift)}

TEST_LIMIT=300
RUN_LIMIT=${LIMIT:-1380}
SWAP_LIMIT=8000

# Also puts each step on the commit, where it can be read even when the Mac hangs and its log is lost.
say() {
  echo "$(date +%T) $*"
  [ -n "$GH_TOKEN" ] || return
  curl -s -m 15 -o /dev/null -H "Authorization: Bearer $GH_TOKEN" "https://api.github.com/repos/$GITHUB_REPOSITORY/statuses/$GITHUB_SHA" \
    -d "$(python3 -c 'import json, sys; print(json.dumps({"state": "success", "context": "simulator " + sys.argv[2], "description": sys.argv[1][:140]}))' "$(date +%T) $*" "$which")" &
}

# Stops a command and everything it started once it takes longer than the given number of seconds.
limit() {
  perl -e '
    my $seconds = shift;
    my $child = fork // die;
    if (!$child) { setpgrp(0, 0); exec @ARGV or die }
    $SIG{ALRM} = sub { kill "TERM", -$child; sleep 3; kill "KILL", -$child; exit 124 };
    alarm $seconds;
    waitpid $child, 0;
    exit($? & 127 ? 1 : $? >> 8)' "$@"
}

swap_used() { sysctl -n vm.swapusage | sed -E 's/.*used = ([0-9]+).*/\1/'; }

memory() {
  say "swap $(swap_used), load $(sysctl -n vm.loadavg | cut -d' ' -f2), $(ps -Aceo rss,pcpu,comm | sort -rn | head -4 | awk '{ printf "%s %d MB %s%%; ", $3, $1 / 1024, $2 }')"
  ps -Aceo rss,pcpu,comm | sort -rn | head -6 | awk '{ printf "    %5d MB %5s%% %s %s\n", $1 / 1024, $2, $3, $4 }'
}

# Looks after the Mac, on its own, for as long as the tests run.
watch_mac() {
  local start=$SECONDS turn=0 reason
  while sleep 10; do
    turn=$((turn + 1))
    if [ $((turn % 2)) = 0 ]; then memory >> memory.log; fi
    reason=
    if [ "$(swap_used)" -gt $SWAP_LIMIT ]; then reason="the Mac ran out of memory"; fi
    if [ $((SECONDS - start)) -gt $RUN_LIMIT ]; then reason="the run took longer than $RUN_LIMIT seconds"; fi
    [ -n "$reason" ] || continue
    say "Stopped: $reason" | tee stopped.log
    memory
    pkill -9 xcodebuild
    pkill -9 -f 'Google Chrome'
    pkill -9 launchd_sim
    return
  done
}

find_device() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
groups = json.load(sys.stdin)["devices"]
print(next(d["udid"] for g in groups.values() for d in g if sys.argv[1] in d["name"]))' "$1"
}

# Right after its start, a simulated device draws every wallpaper and widget, in about 30 programs of 300 MB each. That is more than
# GitHub's Macs can take, and no test needs it. The device remembers what is switched off, but only a new start gets rid of the rest.
prepare() {
  local device service job jobs
  device=$(find_device "$1")
  say "$1: first start"
  limit 60 xcrun simctl boot "$device"
  jobs=
  for service in PosterBoard chronod apsd; do
    # The device takes this only once it has started far enough.
    (for _ in $(seq 60); do
      limit 60 xcrun simctl spawn "$device" launchctl disable "user/foreground/com.apple.$service" 2> /dev/null && exit
      sleep 1
    done; exit 1) &
    jobs="$jobs $!"
  done
  for job in $jobs; do wait "$job" || say "$1: a service could not be switched off"; done
  say "$1: switched off wallpapers and widgets"
  limit 60 xcrun simctl shutdown "$device" || pkill -9 launchd_sim
  say "$1: ready for its second start"
}

if [ "$1" = prepare ]; then
  prepare "$2"
  wait
  exit 0
fi

rm -f stopped.log memory.log
say "Mac: $(sysctl -n hw.ncpu) cores, $(($(sysctl -n hw.memsize) / 1073741824)) GB"
node Fixtures/torbox.mjs > torbox.log 2>&1 &
box=$!
watch_mac &
guard=$!
tv=

start_tv() {
  if [ ! -d ../tv/node_modules ]; then
    (cd ../tv && limit 180 npm ci && limit 60 npm run build) >> tv.log 2>&1
  fi
  node Fixtures/tv.mjs >> tv.log 2>&1 &
  tv=$!
  for _ in $(seq 30); do
    curl -s -m 2 -o /dev/null http://localhost:9301/status && return
    sleep 1
  done
  say "The simulated TV did not start"
}

stop_tv() {
  [ -n "$tv" ] || return
  kill "$tv" 2> /dev/null
  sleep 2
  kill -9 "$tv" 2> /dev/null
  pkill -9 -f 'Google Chrome'
  tv=
}

for name in "${devices[@]}"; do
  [ ! -f stopped.log ] || break
  device=$(find_device "$name")
  say "$name: starting"
  limit 60 xcrun simctl boot "$device"
  limit 240 xcrun simctl bootstatus "$device" -b > /dev/null || say "$name: slow to start"
  if [ "$name" = iPhone ]; then limit 30 xcrun simctl ui "$device" appearance dark; fi
  say "$name: ready"
  memory

  for test in $tests; do
    if [ -f stopped.log ]; then
      say "$name $test: NOT RUN"
      result=1
      continue
    fi
    if [ "$test" = testTV ]; then start_tv; fi
    log="test-$name-$test.log"
    began=$SECONDS
    say "$name $test: starting"
    # Xcode would otherwise collect diagnostics for up to ten minutes after a failure.
    TEST_RUNNER_PICTURES="$PWD/build/pictures/$name" limit $TEST_LIMIT xcodebuild test-without-building \
      -project AirTV.xcodeproj -scheme AirTV -destination "id=$device" -derivedDataPath build/simulator \
      -clonedSourcePackagesDirPath build/packages -only-testing:"AirTVUITests/AppTests/$test" \
      -collect-test-diagnostics never -parallel-testing-enabled NO > "$log" 2>&1
    code=$?
    if [ $code = 0 ] && grep -q "Test Case.*passed" "$log"; then outcome=PASSED; else
      outcome="FAILED ($code)"
      [ $code != 124 ] || outcome="FAILED (took longer than $TEST_LIMIT seconds)"
      result=1
    fi
    say "$name $test: $outcome, $((SECONDS - began)) s"
    if [ "$outcome" != PASSED ]; then
      say "$(grep -m 1 'error:' "$log" | sed -E 's/.*(AppTests.swift:[0-9]+).*\] : /\1 /')"
      grep -E "error:|Test Case|Event:|crash|    t = " "$log" | tail -60 | cut -c1-250
      tail -8 "$log" | cut -c1-250
    fi
    if [ "$test" = testTV ]; then stop_tv; fi
  done

  if [ -f "build/pictures/$name-player.png" ]; then
    limit 20 sips -s format bmp "build/pictures/$name-player.png" --out build/player.bmp > /dev/null
    python3 ../scripts/check-picture.py build/player.bmp || result=1
  fi
  limit 30 xcrun simctl shutdown "$device"
done

[ ! -f stopped.log ] || result=1
kill "$guard" "$box" 2> /dev/null
stop_tv
echo "--- memory"
tail -120 memory.log
echo "--- TV"
tail -20 tv.log 2> /dev/null

# Small copies in the log, so that they can be looked at without downloading anything. The videos are made up.
cd build/pictures || exit 1
for picture in *.png; do
  [ -f "$picture" ] || continue
  limit 20 sips -s format jpeg -s formatOptions 45 -Z 900 "$picture" --out "${picture%.png}.jpg" > /dev/null
  echo "PICTURE $picture $(base64 -i "${picture%.png}.jpg" | tr -d '\n')"
done
exit $result
