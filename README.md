# AirTV

Start a TorBox video on an iPad or iPhone, then carry on from the same spot on an LG webOS TV. It is a personal project.

| Folder | Contents |
| --- | --- |
| `ios` | iPad and iPhone app. The Xcode project is made from `ios/project.yml` with XcodeGen. |
| `tv` | LG TV app and its background service, with tests and the Windows installer |
| `shared` | Messages between the two apps |
| `scripts` | Checks used by the builds |

The current build is a small test app. It checks playback with MPVKit, waking the TV with a shortcut, and pairing and handoff with the TV app.

Each push builds `AirTV.ipa`, unsigned, for installing with Sideloadly, and `AirTV-TV`, the TV app with an installer for Windows. Never commit API keys, video links or home network addresses; `scripts/check-secrets.sh` fails the build if it finds one.
