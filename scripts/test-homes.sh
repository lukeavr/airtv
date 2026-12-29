#!/bin/sh
# Tests the Apple TV's profiles, and importing settings, without Apple's tools: the real hub, homes and stores, with stand-ins for the player, the network and the screen.
# It needs Swift 6, such as in the Docker image swift:latest. The copy goes to the folder given, or to a new one.
set -e
cd "$(dirname "$0")/../ios"
to=${1:-$(mktemp -d)}
mkdir -p "$to/Sources/Homes" "$to/Tests/HomesTests"
rm -f "$to"/Sources/Homes/*.swift "$to"/Tests/HomesTests/*.swift
copy() {
  # Everything in one module, so the modules that Linux does not have are left out.
  name=$(basename "$1")
  { echo 'import Foundation'; echo 'import FoundationNetworking'; echo 'import Observation'
    sed -e '/^import /d' -e 's/^#if os(tvOS)/#if os(Linux)/' -e 's/^\( *\)#if os(tvOS)/\1#if os(Linux)/' "$1"; } > "$to/Sources/Homes/$name.new"
  mv "$to/Sources/Homes/$name.new" "$to/Sources/Homes/$name"
}
for file in AirTV/Core/*.swift AirTV/TV/Messages.swift AirTV/TV/PairedTV.swift AppleTV/Hub.swift AppleTV/HomeOnTV.swift AppleTV/TwitchAccount.swift AirTV/Devices/DeviceKeys.swift AirTV/Devices/DeviceMessages.swift HomeTests/Stand-ins/*.swift; do copy "$file"; done
for name in AppModel EpisodeLookup Home LocalStore MovieDatabase SavedFile SettingsBackup SkipTimes StremioAddon StremioStore SubtitleFinder Times TitleStore TorBox TraktStore; do
  copy "AirTV/Services/$name.swift"
done
# The certificate is made with Apple's own code. Compressing is, too, and so is the button.
rm -f "$to/Sources/Homes/SelfSigned.swift"
sed -i -e '/^\/\/\/ Adds a movie or show to the local library, or removes it once/,$d' -e 's/#if os(Linux)/#if os(tvOS)/' "$to/Sources/Homes/LocalStore.swift"
# The look of the profile, without the rest of that file.
{ echo 'import Foundation'; echo 'import Observation'; sed -n '/^\/\/\/ The accent and wallpaper/,/^}/p' AppleTV/StandIns.swift; } > "$to/Sources/Homes/Look.swift"
cp HomeTests/Tests/*.swift "$to/Tests/HomesTests/"
cat > "$to/Package.swift" <<'END'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "Homes", targets: [
    .target(name: "Homes", swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "HomesTests", dependencies: ["Homes"], swiftSettings: [.swiftLanguageMode(.v5)]),
])
END
# Each in a process of its own, because the profiles start from what an older version saved.
swift test --package-path "$to" --skip ImportTests
swift test --package-path "$to" --filter ImportTests
