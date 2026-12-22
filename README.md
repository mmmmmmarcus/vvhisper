# vvhisper

vvhisper is a mobile keyboard (IME) for iOS, iPadOS and Android. Type in English
or Chinese, use Pinyin offline, or dictate directly in the keyboard. Voice input
uses cloud recognition. Keyboard skins, dictionaries and snippets help you
customize the experience.

- [iOS and iPadOS](ios/README.md) — host app and keyboard extension
- [Android](android/README.md) — system input method and settings app
- [Shared build inputs](shared/) — profile code, app icon and credential staging
- [Service](server/) and [website](website/README.md)

Build from the repository root with `./ios/build.sh` or
`(cd android && ./gradlew :app:assembleDebug)`. See the platform guides for
toolchains and dependencies. The mobile build scripts stage provider credentials
from Keychain or a private file specified by `VVHISPER_PRIVATE_CREDENTIALS`.
Never commit generated credentials or personal profiles.

## Mac archive

Development and releases of vvhisper for macOS have stopped. [macos/](macos/)
is preserved at the `vvhisper-macos-final` snapshot, including its historical
instructions and notices. The mobile builds are independent of this archive.
Siri Remote and Soundcore Work integration continues separately in VibeBridge,
a Mac utility for using those devices with other apps.

See [contributor guidance](AGENTS.md) and the [MIT license](LICENSE).
Third-party components retain their own licenses.
