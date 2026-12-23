<p align="center">
  <img src="website/assets/icon-256.png" width="88" height="88" alt="">
</p>

<h1 align="center">vvhisper</h1>

<p align="center">
  An English and Chinese keyboard for iPhone, iPad and Android.<br>
  Type offline or hold a letter to dictate without leaving your app.
</p>

## Try it

In Chinese mode, type `nihao` and press **Space** to insert **你好**.
To continue by voice, hold a letter, speak, then release. You can switch between
typing and dictation in the same text field.

| On the full keyboard | Gesture |
| --- | --- |
| Switch between English and Pinyin | Tap the language key. |
| Move the cursor | Hold **Space** and drag. |
| Cancel dictation | Slide onto **Delete** while speaking. |
| Translate what you say | Slide onto the language key and release. English becomes Simplified Chinese, and Chinese becomes English. |

**What works offline?** English typing, Chinese Pinyin and cursor movement work
offline. Dictation sends audio to a cloud speech service. Optional polishing
and translation send text to a cloud language service.

## Enable the keyboard

After installing the app, follow the steps for your device.

**iPhone and iPad · iOS or iPadOS 27+**

1. Open **Settings → General → Keyboard → Keyboards → Add New Keyboard** and select **vvhisper**.
2. For dictation, enable **Allow Full Access** for vvhisper and grant microphone access in the vvhisper app.
3. In a text field, hold the globe key and choose **vvhisper**.

**Android · Android 10+**

1. Open **vvhisper**, tap **Enable vvhisper** and turn it on in system settings.
2. Tap **Choose keyboard**, select **vvhisper** and type in the **Try keyboard** field.
3. Grant microphone access if you want to dictate.

## Build from source

Mobile builds exclude provider credentials. Configure the [voice service](server/README.md)
and export `VV_SERVICE_URL` with its HTTPS origin before building for distribution.
Keep user profiles private. Direct access with your own imported keys is available
only in local debug builds without a service URL.

Run the command for your platform from the repository root.

| Platform guide | Requirements | Build |
| --- | --- | --- |
| [iOS and iPadOS](ios/README.md) | Xcode 27+, XcodeGen, Python 3 and Apple signing for the app and keyboard extension | `./ios/build.sh` |
| [Android](android/README.md) | JDK 17 or 21, Android SDK 35 and Python 3.9+ | `(cd android && ./gradlew :app:assembleDebug)` |

## What happened to the Mac app?

Development and releases of vvhisper for macOS have ended. The [Mac source](macos/)
remains available for reference. The older Mac downloads do not include the mobile keyboard.

Siri Remote and Soundcore Work support continues in [VibeBridge](https://github.com/mmmmmmarcus/VibeBridge),
a separate Mac utility that lets other apps use those devices as microphones.
The VibeBridge repository is private.

## License

vvhisper is [MIT licensed](LICENSE). Third-party components retain their own licenses.
