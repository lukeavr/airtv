# AirTV

Start a TorBox video on an iPad or iPhone, then carry on from the same spot on an LG webOS TV. It is a personal project.

| Folder | Contents |
| --- | --- |
| `ios` | iPad and iPhone app. The Xcode project is made from `ios/project.yml` with XcodeGen. Its rules, in `ios/AirTV/Core`, are tested with `swift test`. |
| `tv` | LG TV app and its background service, with tests and the Windows installer |
| `shared` | Messages between the two apps |
| `scripts` | Checks used by the builds |

The iPad and iPhone app has its library and player. Handing off to the TV worked in an earlier test build and is being added to these screens next.

Each push builds `AirTV.ipa`, unsigned, for installing with Sideloadly, and `AirTV-TV`, the TV app with an installer for Windows. Never commit API keys, video links or home network addresses; `scripts/check-secrets.sh` fails the build if it finds one.
