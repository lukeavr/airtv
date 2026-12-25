# AirTV

Start a TorBox video on an iPad or iPhone, then carry on from the same spot on an LG webOS TV. It is a personal project.

| Folder | Contents |
| --- | --- |
| `ios` | iPad and iPhone app. The Xcode project is made from `ios/project.yml` with XcodeGen. |
| `scripts` | Checks used by the builds |

The current build is a small test app. It checks that MKV files play with MPVKit, and that a notification can run a wake shortcut without opening Shortcuts.

Each push builds `AirTV.ipa`, unsigned, for installing with Sideloadly. Never commit API keys, video links or home network addresses; `scripts/check-secrets.sh` fails the build if it finds one.
