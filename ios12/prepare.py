#!/usr/bin/env python3
"""Copies the rules and calls that the main app also has to `Shared/`, changed so that they work on iOS 12.

iOS 12 has no async and await. This code only uses them to wait for an answer, so here it simply waits, on a thread in the background (see
`Work.swift`). What else iOS 12 lacks is in `Shims/`. The code in `ios/` stays as it is, and every change there reaches this app too.

Every patch has to find its place. When the main app's code moves on, this stops with the name of the file instead of leaving a change out.
"""
import re
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
IOS = HERE.parent / "ios" / "AirTV"
OUT = HERE / "Shared"

# What this app does not use, or not yet.
LEFT_OUT = {"AppleRemoteCoding", "SelfSigned", "YouTube", "Twitch", "Places", "MoreMenu"}
SERVICES = ["Services/MovieDatabase", "Services/TorBox", "Services/SavedFile", "Services/Keychain", "Services/StremioAddon", "Services/EpisodeLookup", "TV/Messages", "TV/PairedTV"]

# (file, old, new). `old` has to be in the file exactly once.
PATCHES = [
    ("Core/Backup", ".sortedKeys, .withoutEscapingSlashes] : [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]", ".sortedKeys] : [.prettyPrinted, .sortedKeys]"),
    ("Core/Backup", "time.formatted(.iso8601)", "Old.text(time)"),
    # The rest of JSON5 is not needed for a file that AirTV wrote.
    ("Core/Backup", "        decoder.allowsJSON5 = true\n", ""),
    ("Core/Backup", "from: file.starts(with: mark) ? file.dropFirst(mark.count) : file)", "from: Old.withoutSpareCommas(file.starts(with: mark) ? Data(file.dropFirst(mark.count)) : file))"),
    ("Core/Download", 'try? Date("\\(text.prefix(19).replacingOccurrences(of: " ", with: "T"))Z", strategy: .iso8601)',
     'Old.date("\\(text.prefix(19).replacingOccurrences(of: " ", with: "T"))Z")'),
    ("Core/Explore", "(now + Double(days) * 24 * 60 * 60).formatted(.iso8601.year().month().day())", "String(Old.text(now + Double(days) * 24 * 60 * 60).prefix(10))"),
    ("Core/Library", "var allFolders: some Collection<Folder>", "var allFolders: Dictionary<String, Folder>.Values"),
    ("Core/LibraryForTV", "size.formatted(.byteCount(style: .file))", "Old.size(size)"),
    ("Core/TrackChoice", "Locale.Language(identifier: start).languageCode?.identifier(.alpha2) ?? start", "Old.shortLanguage(start)"),
    ("Core/WebSubtitles", 'fileName.replacing(#/\\.[A-Za-z0-9]{2,4}$/#, with: "")', 'fileName.replacingOccurrences(of: "\\\\.[A-Za-z0-9]{2,4}$", with: "", options: .regularExpression)'),
    # iOS 12 has no Regex.
    ("Core/WebSubtitles", '(item["url"] as? String)?.firstMatch(of: #//file/([0-9]{1,15})$/#) else', '(item["url"] as? String).flatMap({ Old.groups("/file/([0-9]{1,15})$", in: $0).first }) else'),
    ("Core/WebSubtitles", "String(match.1)", "match[1]"),
    ("Core/WebSubtitles", "text.matches(of: #/(\\d+):(\\d\\d):(\\d\\d)[,.](\\d{1,3})\\s*-->/#).compactMap", 'Old.groups("(\\\\d+):(\\\\d\\\\d):(\\\\d\\\\d)[,.](\\\\d{1,3})\\\\s*-->", in: text).compactMap'),
    ("Core/WebSubtitles", "Double(match.1), let minutes = Double(match.2), let seconds = Double(match.3)", "Double(match[1]), let minutes = Double(match[2]), let seconds = Double(match[3])"),
    ("Core/WebSubtitles", '"0.\\(match.4)"', '"0.\\(match[4])"'),
    ("Core/TraktClient", "(try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))", "Old.date(text)"),
    ("Core/TraktClient", "Date(timeIntervalSince1970: time / 1000).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))", "Old.text(Date(timeIntervalSince1970: time / 1000), parts: true)"),
    ("Services/TorBox", "guard let (_, response) = try? session.bytes(for: request) else { return false }\n        return [401, 403, 404, 410].contains((response as? HTTPURLResponse)?.statusCode)",
     "return [401, 403, 404, 410].contains(Old.status(request))"),
    ("Services/StremioAddon", "let (_, response) = try session.bytes(for: request)\n        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }\n        return response",
     "return try Old.response(to: request)"),
    ("Services/SavedFile", "Task { in EventLog.shared.add(\"Saving failed: \\((error as NSError).code)\") }", "EventLog.shared.add(\"Saving failed: \\((error as NSError).code)\")"),
]

# Applied everywhere, in this order.
RULES = [
    (r"\bresponse\.value\(forHTTPHeaderField: ", "response.header("),
    (r"\bimport CryptoKit\n", ""),
    (r"@MainActor\n?\s*", ""),
    (r" async throws\b", " throws"),
    (r"\) async\b", ")"),
    (r"\bawait ", ""),
    (r"Task\.sleep\(for: \.seconds\(", "Old.sleep(("),
    (r"[ ]*try Task\.checkCancellation\(\)\n", ""),
    (r"\bDate\.now\b", "Date()"),
    (r"(?<![\w)\]?!])\.now\b(?!\()", "Date()"),
    (r"\.appending\(path: ", ".adding(path: "),
    (r"\.appending\(queryItems: ", ".adding(queryItems: "),
    (r"\.append\(queryItems: ", ".add(queryItems: "),
    (r"session\.data\(for: ", "session.answer(to: "),
    (r"directoryHint: \.isDirectory", "isFolder: true"),
    (r"(?m)^        \.applicationSupportDirectory$", "        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]"),
]


def main():
    shutil.rmtree(OUT, ignore_errors=True)
    OUT.mkdir()
    names = [f"Core/{path.stem}" for path in sorted((IOS / "Core").glob("*.swift")) if path.stem not in LEFT_OUT] + SERVICES
    patched = set()
    for name in names:
        text = (IOS / f"{name}.swift").read_text()
        for rule, new in RULES:
            text = re.sub(rule, new, text)
        for place, (file, old, new) in enumerate(PATCHES):
            if file != name:
                continue
            if text.count(old) != 1:
                sys.exit(f"{name} has changed: found {text.count(old)} times: {old[:80]}")
            text = text.replace(old, new)
            patched.add(place)
        (OUT / f"{Path(name).name}.swift").write_text(text)
    # The app icon. iOS 12 has only the light one.
    icon = OUT / "Assets.xcassets" / "AppIcon.appiconset"
    icon.mkdir(parents=True)
    shutil.copy(IOS / "Assets.xcassets" / "AppIcon.appiconset" / "light.png", icon / "light.png")
    (icon / "Contents.json").write_text(
        '{"images": [{"filename": "light.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}], "info": {"author": "xcode", "version": 1}}\n'
    )
    missing = [PATCHES[place][0] for place in range(len(PATCHES)) if place not in patched]
    if missing:
        sys.exit(f"Patches for files that are not copied: {missing}")
    print(f"{len(names)} files are in {OUT.name}")


main()
