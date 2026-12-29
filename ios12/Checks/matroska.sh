#!/bin/bash
# Compares the app's MKV code, given as the first argument, with ffprobe on files made here. They are kept in the second.
set -euo pipefail
work=$2
mkdir -p "$work"
make() { ffmpeg -v error -f lavfi -i testsrc2=s=640x360:r=24000/1001 -f lavfi -i sine -t 8 -c:a aac "$@"; }
make -c:v libx265 -pix_fmt yuv420p -x265-params log-level=error:keyint=48 "$work/8.mkv"
make -c:v libx265 -pix_fmt yuv420p10le -x265-params log-level=error:keyint=48 "$work/10.mkv"
make -c:v libx265 -pix_fmt yuv420p10le -x265-params log-level=error:keyint=48:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc "$work/pq.mkv"
make -c:v libx265 -pix_fmt yuv420p10le -x265-params log-level=error:keyint=48:ref=5:bframes=8:scaling-list=default:colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc "$work/hlg.mkv"
make -c:v libx264 -pix_fmt yuv420p -g 48 -cluster_time_limit 700 "$work/h264.mkv"

for name in 8 10 pq hlg h264; do
  ffprobe -v error -select_streams v -show_entries packet=pts_time,size,flags -of csv=p=0 "$work/$name.mkv" |
    awk -F, '{ printf "%d %d %s\n", $1 * 1000 + 0.5, $2, ($3 ~ /K/) ? "key" : "" }' > "$work/expected"
  "$1" "$work/$name.mkv" > "$work/found"
  head -1 "$work/found"
  tail -n +2 "$work/found" | diff - "$work/expected" > /dev/null || { echo "FAILED: $name differs from ffprobe"; exit 1; }
  # From the middle, the pictures must be the last ones of the whole list.
  "$1" "$work/$name.mkv" "$(($(wc -c < "$work/$name.mkv") / 4))" | tail -n +2 > "$work/part"
  count=$(wc -l < "$work/part")
  [ "$count" -gt 20 ] && tail -n "$count" "$work/expected" | diff - "$work/part" > /dev/null || { echo "FAILED: $name from the middle, $count pictures"; exit 1; }
done
[ "$(for name in 8 10 h264; do "$1" "$work/$name.mkv" | head -1 | awk '{ print $3 }'; done | xargs)" = "8-bit 10-bit 8-bit" ] || { echo "FAILED: wrong depth"; exit 1; }
# The last number is what the decoder's settings say, without help from the file around them.
for wanted in "pq 16" "hlg 18"; do
  [ "$("$1" "$work/${wanted% *}.mkv" | head -1 | awk '{ print $NF }')" = "${wanted#* }" ] || { echo "FAILED: wrong brightness for $wanted"; exit 1; }
done
echo PASSED
