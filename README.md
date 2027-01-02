# AirTV

Start a TorBox video on an iPad or iPhone, then carry on from the same spot on an LG webOS TV or an Apple TV 4K. It is a personal project.

**Taking over the project? Read the [handover](docs/AirTV%20handover.md) first.**

| Folder | Contents |
| --- | --- |
| `ios` | iPad and iPhone app. The Xcode project is made from `ios/project.yml` with XcodeGen. Its rules, in `ios/AirTV/Core`, are tested with `swift test`. |
| `ios/AppleTV` | Apple TV app. It shares its rules, services and player with the iPad and iPhone app. |
| `ipados16` | The same app for iPads that stop at iPadOS 16, made from the code in `ios` |
| `tv` | LG TV app and its background service, with tests and the Windows installer |
| `shared` | Messages between the apps |
| `scripts` | Checks used by the builds |
| `docs` | Handover, design document, functional spec, and older versions in `archive` |

An app for the first iPad Air on iOS 12 is in [pull request 9](https://github.com/lukeavr/airtv/pull/9).

A push builds what it changed: `AirTV.ipa`, unsigned, for installing with Sideloadly, `AirTV-AppleTV.ipa` for installing on an Apple TV with atvloadly, and `AirTV-TV`, the TV app with an installer for Windows. The iPadOS 16 app is started by hand under Actions. Never commit API keys, video links or home network addresses; `scripts/check-secrets.sh` fails the build if it finds one.

The apps are kept in step with each other: see [Keeping the apps in sync](docs/Keeping%20the%20apps%20in%20sync.md).
