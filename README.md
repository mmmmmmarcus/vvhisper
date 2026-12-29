<p align="center">
  <img src=".github/assets/vvhisper.png" width="88" height="88" alt="">
</p>

<h1 align="center">vvhisper</h1>

<p align="center">
  An English and Chinese keyboard for iPhone, iPad and Android.<br>
  Type offline or hold a letter to dictate without leaving your app.
</p>

<p align="center">
  <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
</p>

## Try it

In Chinese mode, type `nihao` and press **Space** to insert **你好**.
To continue by voice, hold a letter, speak, then release. You can switch between
typing and dictation in the same text field.

| On the full keyboard | Gesture |
| --- | --- |
| Switch between English and Pinyin | Tap the language key. |
| Move the cursor | Hold **Space** and drag. |
| Translate between English and Simplified Chinese | While dictating, slide up to the left side of the candidate bar and release on **Translate**. |
| Cancel dictation | Slide up to the right side of the bar and release on **×**. |

Changed your mind? Slide back onto the letters before releasing to insert
what you said in the original language.

## Offline typing

English suggestions, autocorrection and Chinese Pinyin work without a network
connection. Press **Backspace** immediately after an English autocorrection to
undo it.

In **Typing Settings**, you can adjust how Pinyin candidates are ranked.

- **Learn My Words** is on by default. When you build a name one character at a
  time, the keyboard can offer it as a single candidate next time. Learned words
  stay on this device. Use **Clear Learned Words** to reset them.
- **Fuzzy Pinyin** is off by default. Turn it on to match similar sounds such as
  `z/zh`, `n/l` and `in/ing`.
- **Sentence Prediction** is on by default. It uses the
  on-device Wanxiang language model to rank whole phrases. Turn it off for
  word-by-word ranking.

## Enable the keyboard

After installing the app, follow the steps for your device.

**iPhone and iPad · iOS or iPadOS 27+**

1. Open **Settings → General → Keyboard → Keyboards → Add New Keyboard** and select **vvhisper**.
2. For dictation, enable **Allow Full Access** for vvhisper. Open the vvhisper app, grant microphone access and check **Voice Access**.
3. In a text field, hold the globe key and choose **vvhisper**.

**Android · Android 10+**

1. Open **vvhisper**, tap **Enable vvhisper** and turn it on in system settings.
2. Tap **Choose keyboard**, select **vvhisper** and type in the **Try keyboard** field.
3. For dictation, grant microphone access. Open **Voice Access**, enter the invitation code from your voice service operator and tap **Pair device**. Codes expire after 10 minutes.

## What leaves the device?

Dictation requires an internet connection. Speech recognition sends audio to
Seed ASR. Polishing and translation send the transcript to Ark.
Polishing also includes any entries you added to the voice dictionary.
Words learned automatically while typing stay on your device.

On iPhone, iPad and Android, the keyboard obtains credentials from a
Cloudflare Worker. Audio goes directly to Seed ASR 2.0. Polishing and translation
send text directly to Ark. Devices share four rotating speech keys and receive
individual Ark credentials. Older proxy clients keep their original route.

## Build from source

Run the command for your platform from the repository root. The default debug
build lets you try offline typing without setting up a voice service.

| Platform guide | Requirements | Build |
| --- | --- | --- |
| [iOS and iPadOS](ios/README.md) | Apple silicon Mac, Xcode 27+, XcodeGen, Python 3.9+ and Apple signing for the app and keyboard extension | `./ios/build.sh` |
| [Android](android/README.md) | JDK 17 or 21, Android SDK 35 and Python 3.9+ | `(cd android && ./gradlew :app:assembleDebug)` |

The first build downloads the 384 MB Wanxiang model and packages it with
the keyboard. Turning off Sentence Prediction does not reduce the
download size.

### Voice in your own build

This repository contains no provider keys. A build from source has offline typing
only. The author's voice service rejects it: on iOS the service accepts only
TestFlight and App Store copies signed by the author, and on Android each device
needs a one-time code from the author. For voice, use your own Seed and Ark accounts.

For distribution, follow the [voice service setup guide](server/README.md)
and export `VV_SERVICE_URL` as the HTTPS origin before building. Both platforms require
the [Worker’s direct credential endpoint](server/README.md#direct-mobile-credentials).
iOS uses App Attest and Android uses one-time pairing codes.

Keep provider keys and personal JSON profiles out of Git. Local debug builds
without a service URL can use keys from an imported profile.

## What happened to the Mac app?

Development and releases of vvhisper for macOS have ended. The [Mac source](macos/)
remains available for reference. The Mac downloads have been removed.

Siri Remote and Soundcore Work support continues in [VibeBridge](https://github.com/mmmmmmarcus/VibeBridge),
a separate Mac utility that lets other apps use those devices as microphones.
The VibeBridge repository is private.

## License

vvhisper is released under the [MIT License](LICENSE). Third-party components retain their own licenses.
