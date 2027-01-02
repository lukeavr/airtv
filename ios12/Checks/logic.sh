#!/bin/bash
# Runs the app's stores on Linux with stand-ins for TorBox and The Movie Database. Give the Swift compiler, or it uses `swiftc`.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
python3 -I prepare.py
for file in Shared/*.swift Shims/*.swift Link/TVSession.swift AirTV/{Model,Titles,TV,LG,Options,Addons,TraktAccount,Upcoming,OnlineSubtitles}.swift Checks/logic/*.swift; do
  case $file in */Keychain.swift | */SavedFile.swift | */Digest.swift) continue ;; esac
  # Networking is a part of its own on Linux.
  { echo "import FoundationNetworking"; grep -v '^import NaturalLanguage' "$file"; } > "$work/$(basename "$file")"
done
# The parts of two more files that need no screen.
{ echo "import Foundation"; sed -n '/^func seconds/,$p' AirTV/Basics.swift; } > "$work/Basics.swift"
{ echo "import Foundation"; sed -n '/^typealias SettingsBackup/,/^\/\/\/ Shows what a file has/p' AirTV/ImportPage.swift; } > "$work/Import.swift"
{ echo "import Foundation"; echo "import FoundationNetworking"; sed -n '/^\/\/\/ Fetches a part/,/^\/\/\/ Shows how far/p' AirTV/Playing.swift; } > "$work/Fetch.swift"
"${1:-swiftc}" -swift-version 5 -D DEBUG -suppress-warnings -o "$work/logic" "$work"/*.swift
node Checks/standins.mjs > /dev/null &
trap 'kill $!' EXIT
sleep 1
AIRTV_TORBOX=http://localhost:9300 AIRTV_TMDB=http://localhost:9302 AIRTV_TRAKT=http://localhost:9303 NO_PROXY=localhost no_proxy=localhost timeout 60 "$work/logic" Checks/settings.json
