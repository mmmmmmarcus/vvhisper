<!-- Settings parity (2026-12-02): Voice Input and On-screen Keyboard keep the same
page hierarchy as iOS. Navigation uses Material rows and a toolbar Back action.
Snippet is a page with a Material editor sheet; Dictionary uses list/add/edit;
Haptics exposes both sliders directly. System Keyboard Settings opens Android
settings directly. Choose/Create Profile remembers a document URI; Sync Now
exchanges changes with that document and asks which copy to keep on conflict.
Android file sync is explicit, not automatic iCloud synchronization. -->
<!-- English autocorrection, 2026-12-02: Auto-Correction is default on and separate
from English Word Suggestions. Both platforms use the same bundled frequency
corpus and bounded edit policy. Immediate Backspace undoes a correction, including
its separator, without reapplying it on the next Space. Cursor/field changes,
host opt-out, names, URL/email/password fields and mixed-script context prevent
automatic edits. Corpus attribution and CC-BY-SA-4.0 notice ship with the data. -->
# vvhisper for Android

Distribution builds use the [Worker](../server/README.md#direct-mobile-credentials)
for pairing and signed leases. Set `VV_SERVICE_URL` before building. The keyboard
warms an in-memory lease on appearance, streams audio directly to Seed ASR 2.0
and sends polishing or translation requests directly to Ark. Debug builds without
a service URL keep their local configuration.

> JSON profiles (2026-12-01): provider keys are no longer bundled. Import a
> user-owned JSON profile for keys, dictionary, snippets and preferences. Mac and
> iOS can link a file in iCloud Drive for read/write sync. Keep profile files private.
> See `macos/Design/UserProfiles.md` in the repository root.



vvhisper is a native Android input method and companion settings app for Android 10 and later. Enable it in **vvhisper → Enable vvhisper**, select it with **Choose keyboard**, then open **Try keyboard** or a text field in another app. Dictation runs in the active keyboard and keeps the current editor on screen. If microphone permission is missing, tap the keyboard’s **Settings** action to grant it, then retry. Typing works offline.

### Dictation modes, recovery and diagnostics — 2026-12-28

**Voice Input → Dictation Mode** replaces the polishing switch. The old Off setting
becomes Balanced.

| Mode | Recognition | Polishing |
| --- | --- | --- |
| Fastest | Live session only | Off |
| Balanced | Live session plus the parallel accurate session | Off |
| Slower, polished | Same as Balanced | Seed 2.0 Mini, including dictionary corrections |

A hold's audio stays in memory until it ends. If the live session drops while you
are speaking, the keyboard reopens it once and replays the hold. If both sessions
fail, or both return nothing although speech was heard, the whole hold is sent once
more after release. Rejected access and exhausted quota are never retried. A hold
ends normally shortly before the two-minute limit.

With **Learn My Words** on, choosing the same two Chinese words in a row twice makes
the keyboard suggest the second one. Space still types a space. Pairs stay in
no-backup storage, and **Clear Learned Words** erases them too. Neither pairs nor
Pinyin words are learned in fields that set `IME_FLAG_NO_PERSONALIZED_LEARNING`.

**Diagnostics** records fixed event names, timing, error classes and HTTP statuses
after you tap Start Recording. It never contains audio, typed text, transcripts or
credentials. Export it as Markdown, JSON or plain text.

### Dictation targets and expanded Delete — 2026-12-02

During dictation all key legends fade and the keys respond to voice level.
On the full keyboard, slide into the candidate strip. Release on the left to
translate between Chinese and English or on the right to discard; there is no center Send target. Each icon grows and gives one tap on entry when haptics are enabled. Slide back to the
keys before releasing to insert the spoken language.

Holding Delete expands one continuous cap left across M through the N key, revealing
a trash icon. Sliding into that target clears the current field; releasing or
cancelling collapses the cap. The artwork is drawn inside the keyboard overlay,
without changing key layout or relying on a popup window. Reduced-motion settings
apply the final geometry immediately. Mini mode exposes a key-sized target at the
right edge of its wider Dictate key.

### iOS feature parity — 2026-12-02

Android 0.1.1 (3) aligns the settings hierarchy, flat language carousel, shared
21 sp letter/number/symbol typography, symbol-only Return keys, explicit-tap
English suggestions and snippet candidates with the current iOS keyboard.
A single `@` opens snippets, and typing
an exact abbreviation offers its content beside ordinary English/Pinyin candidates.
No shortcut-strip history or snippet launcher remains; both use shared content pills.
See [the parity audit](Design/IOSParity.md) for platform differences. Android Sync
matches iOS’s four settings groups and Syncing States / Syncing Options sections. Choose Profile reads a JSON file; Create New Profile exports the current values; Sync Now offers explicit Read Profile / Write Profile actions. Android sync remains manual file transfer; automatic iCloud sync is Apple-only.
Historical sections below describe earlier implementations where noted.

### Android gesture polish — 2026-11-30

Letter and symbol labels use 22sp (20sp in the floating layout), with smaller
function icons. Empty-header shortcut reveals follow a left drag and settle in
180ms; drag right from the row's leading edge to dismiss. Cancelled pulls return
to their starting state, and candidates retain their own scrolling gestures.
Swipe left from Delete to remove the preceding word on release; cancellation
preserves the editor. Holding Delete reveals a neutral animated trash target over
the adjacent key for clear-all. Compact transitions keep label proportions instead
of stretching text. Motion respects Android's disabled-animation setting.

### Using the keyboard

Character keys show a Soft lift preview: a single curved outline connected to the
pressed key, matching iOS. It appears and disappears immediately without animation.
The preview is drawn inside the keyboard overlay, clamped at the edges, and never
intercepts touches or changes key layout. These keys do not change color when
pressed. Function keys and every key on the number pads have no preview: they
change color on touch-down and back on release, without a ripple or fade. Release, cancellation, holds, layout
changes and dismissal clear it.

- Tap **EN / 中** beside **?123** for direct English or Simplified Chinese Pinyin. Type `nihao` and press Space for **你好**. Swipe the strip for more candidates or expand it. Return accepts the original spelling while composing.
- Hold a letter or a gap for 200 ms to dictate. Release over the keys to insert. In the candidate strip, release on the left to translate or on the right to cancel. Sliding outside cancels. The mini Dictate key also exposes start/stop to accessibility activation.
- Swipe up on a top-row letter to enter its displayed digit. The smiley opens the local emoji panel and the numeric keypad is available from the symbol page. The symbol page includes the comma. The full-size letter keyboard shows suggestions as you type and keeps the candidate strip at a stable height. English words and Chinese candidates can also suggest up to three local CLDR emoji. Tap an emoji to replace the current word.
- Hold Space and drag to move the caret. Hold Enter to insert a line break. Hold Delete to repeat, then drag to the broom to clear the field. Hold Language to open Android’s input-method picker.
- Pinch in for the compact keyboard and out for full size. In compact mode, hold the microphone to dictate. Landscape phones show a movable floating keyboard. Wide tablet layouts split the letters and spacebar. System colors follow appearance and wallpaper on Android 12 and newer.
- Swipe left on an empty candidate strip on any palette to reveal Clipboard History and Snippets; typing hides the strip. With no clipboard items or snippets yet, the revealed strip shows a one-line hint for 3 seconds, then returns to the empty strip. Paste Code appears only for a newly copied code and expires after two minutes. Android 11 and newer can show inline suggestions from the selected autofill provider. The keyboard uses the host editor’s action for Next, Search, Send and Done.
- Key feedback follows system haptics by default. Settings also offers adjustable strength and sharpness where supported by the phone’s vibrator.

### Speech and privacy

Builds without a Seed credential fall back to the device’s Android speech recognition service. Availability, offline operation and language switching depend on the provider and installed language models. The keyboard asks for English/Chinese switching on Android 14 and newer.

The imported Seed credential enables Volcengine streaming recognition and a parallel final refinement, matching the iOS two-stream approach. Only an explicit dictation session captures audio. The keyboard uses the editor’s composing span for partial text and commits the final result in place. It skips voice in password fields. vvhisper does not save recordings or transcripts. Clipboard history is retained locally as described below.

### Build and test

Use a JDK 17 or 21, Android SDK Platform 35 and Python 3.9 or later. Run from this folder.

```sh
./gradlew assembleDebug lintDebug testDebugUnitTest
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

For the instrumented tests, select vvhisper on an unlocked test device and run:

```sh
./gradlew assembleDebugAndroidTest
adb install -r app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb shell am instrument -w app.vvhisper.keyboard.test/androidx.test.runner.AndroidJUnitRunner
```

The keyboard test injects taps into the actual IME and checks the text in the companion app. The Seed transport test uses synthetic PCM and scripted WebSocket replies to check live text, refinement and cancellation. Live recognition accuracy, autofill-provider integration and physical haptic feel require separate device checks.

### Google Play bundle — 2026-12-29

`VV_SERVICE_URL=https://… ./release-bundle.sh` builds the signed AAB. It targets API 36.
The grammar model ships as the install-time asset pack `grammar`, so it does not count
toward the base module; APK builds carry it inside the APK instead. The upload key is
`~/Library/Application Support/vvhisper-release/android-upload.p12`, with its password
in the login Keychain item `vvhisper-android-upload`. Neither belongs in Git. Raise
`versionCode` for every upload.

### Dictionary

Chinese candidates come from librime with the same compiled Rime Ice tables, glossaries and schemas as iOS (see the Rime section below). The Gradle build also generates a read-only SQLite asset from those dictionaries in [the iOS resource directory](../ios/Typing/Resources/Rime/); it serves only English/Pinyin disambiguation and emoji keyword lookup. Sentence ranking uses the same grammar model as iOS.

The APK includes the dictionary provenance and full Rime Ice GPL-3.0 and vvhisper lexicon MIT license texts. Regenerate the database with [the dictionary compiler](scripts/dictionary.py). See the [shared dictionary attribution](../ios/THIRD_PARTY_NOTICES.md).

The bundled monochrome 1Password mark matches the iOS asset; see the shared
[third-party notices](../ios/THIRD_PARTY_NOTICES.md). Unicode Emoji 16.0 and Unicode
License V3 are copied into generated assets from ios/Shared at build time.

The key legends use a regular-weight subset of Google Sans from [Google Fonts](https://github.com/google/fonts/tree/main/ofl/googlesans). Its [SIL Open Font License](app/src/main/assets/licenses/GoogleSans-OFL.txt) ships in the APK.

### Polish dictation

Typing or deleting during polishing cancels the pending request and preserves
the visible transcript plus your edits. Late responses cannot replace the edited
text. This applies to touch keys, direct editing actions and hardware key input.

Import the Ark credential through your JSON profile. Polishing uses Seed 2.0 Mini with thinking disabled. Its key is stored separately from the Seed speech-recognition credential. The default mode is Slower, polished. After release, a live final may start editing while refinement finishes; only an exact matching selected transcript can reuse that result. Polishing has a 3-second budget, and short ordinary replies skip it. Missing credentials, a failed request, or the budget expiry leave the recognition result in place. The keyboard keeps the draft in Android’s native composing range while polishing. Each host editor controls its underline appearance. Editors that cannot confirm the draft range keep the recognition result locally.

**Sentence Punctuation** defaults on. For a short, single-sentence dictation, it preserves the spoken ending or adds a period (。 for text containing Han characters). Turning it off removes terminal sentence punctuation. The setting applies after optional polishing. Longer passages, multiple sentences and ambiguous dotted text keep their recognized or polished endings.

## Local clipboard history — 2026-11-20

The symbols page shows a horizontally scrollable row with 1Password, Messages, snippets, a fresh verification code when available, and a pill for each recent clip. Tap a clip to insert its full original text. The clock opens Clipboard History, containing the last five unique text clips
observed while the keyboard is visible or explicitly pasted through vvhisper.
Repeated copies move to the top; saved-item selection does not reorder the list
or replace the system clipboard. Clear History deletes only our stored list.
This is vvhisper-owned history going forward, not recovery of an OS history list.
Copies while inactive may be unavailable. Clips explicitly marked sensitive by
the source app, non-text clips and secure-field observations are excluded.

Exact text is bounded to 20,000 UTF-16 units per item. History is AES-GCM encrypted
with a dedicated Android Keystore key in no-backup storage; encryption failures
retain only the bounded in-memory list, never a plaintext disk fallback. Nothing
is logged or sent to speech/polishing providers. Selection rechecks the focused
connection, selection and surrounding context before insertion.

## Snippets

Open **Typing → Manage snippets** in the Android app to create, edit, or delete a snippet.
On the symbols keyboard, tap **@@** to browse snippets, or type **@@** followed by an
abbreviation and tap the match to expand it. Abbreviations are case-insensitive.
Multiline content is inserted verbatim. Snippets use separate encrypted device-local
storage, excluded from backup and settings transfer.

Dictation completion budgets, 100/200 ms packet comparison, and duration-only timing exports are documented in [Dictation latency](../macos/Design/DictationLatency.md).

### Gesture comparison with iOS (2026-11-30)

Compared the live UIKit handlers and `KeyboardModeGesture`, `DeleteKeyExpansion`,
`QuietKeyFeedback`, `CandidatePanel`, `SymbolAlternativesView` and `ClipPillStrip`
with Android's routed touch handlers. Historical unused editing-pill code is not
part of the comparison; ordinary letters do not gain destructive editing swipes.

Android now keeps its measured IME canvas stable while a pinch moves and fades
row artwork with the fingers, then settles or restores it before committing mode.
Legends remain unscaled. Candidate pulls intercept touches starting on words,
cancelling the word tap; their transition uses translation/alpha instead of
animating layout bounds. Held Delete has a 180 ms reveal and 120 ms dismissal,
and repeat/clear operations recheck the editor destination. Alternative symbols
show their initial selection and cancel selection outside the picker corridor.
Quiet-key legends fade over 120 ms, interruption restores them, and voice response
uses the shared 0.65 power curve. Disabled system animators suppress displacement
and use a stationary voice indication. Key previews and ordinary typing stay immediate.

Platform adaptations: Android uses native caret key events, input-method picker,
scrolling and haptic feedback. Its mode transition uses row artwork rather than
iOS's remote-host snapshot faces. Live ASR/audio-level appearance is not established
by synthetic gesture tests; no microphone recording is needed for those tests.

### Live dictation visuals (2026-11-30)

Phone 0072 live-microphone testing found quiet recognized speech below the old
linear `RMS * 8` visual gate. `VoiceLevel` now maps -70…-24 dBFS to the display
range before the existing 6% normalized gate and 35/140 ms envelope. This changes
only visual sensitivity, never captured PCM or audio sent for recognition.
Key lighting interpolates between capture updates, and cancellation/release drops
queued level callbacks and restores legends. Nonfinite levels cannot enter paint.
Owned provisional recognition results now update the composing span immediately,
instead of waiting for two matching partials; final refinement can still revise it.

`KeyboardSmokeTest#liveDictationAnimationLifecycle` requires explicit
`-e liveDictation true`; it opens the real phone microphone and uses the configured
recognition provider. It never plays or saves audio or prints transcripts.
`-e requireSpeech true` additionally requires measured center-key illumination and
streaming editor output, so run that variant only with a coordinated speaker.
`voiceLightingPaintsAndCancelsOnDevice` separately checks actual rendered pixels
and interruption using controlled visual levels, with no microphone or playback.

### Candidate and action-key design (2026-11-30)

Chinese and English candidates share 18 sp regular typography and a 44 dp row,
centered in the 48 dp header. The selected background is a 32 dp-high rounded
rectangle (6 dp radius), with 12 dp horizontal text clearance. Expanded candidates
use the same metrics and replace the four-row key canvas without shifting the
editor. Material Symbols expand-more/expand-less controls accompany the downward
pull gesture, including pulls starting on a word.

Return uses 2.5 units in the bottom row; action states (Send/Search/Go/Done/Next)
invert fill and ink, while ordinary Return retains the neutral function-key fill.
The language key paints both EN and 中 in opposite corners; a 160 ms emphasis
crossfade and size transition marks the active language without changing hit bounds.
System-disabled animations apply the endpoint immediately. Keyboard function
icons are bundled Google Material Symbols Rounded; see MATERIAL_SYMBOLS.md and
the accompanying Apache license.

Shortcut-strip clipboard presentation: show each recent clip directly as a
content-preview pill, newest first, with one-tap insertion. A fresh code pill
still offers the extracted code. The separate Clipboard History menu button is
removed; Snippets follows the clip pills in the same horizontal scroller. Empty
history leaves Snippets available. Existing secure-field and destination guards
continue to apply.

Saved snippets now follow clipboard entries as individual pills in the same strip,
showing abbreviation and a short content preview. Revealing the strip reloads the
saved list; tapping a snippet revalidates its revision and editor destination and
inserts it directly without deleting a prefix. There is no Snippets launcher pill.
The existing typed-abbreviation suggestion flow remains available.

Letter keys no longer show top-row number legends or insert digits on upward
flicks. Numbers remain on the existing number/symbol palette and numeric layouts.

### App-owned complete clipboard history (2026-11-30)

Android now retains all observed nonempty text clips, deduplicated newest-first,
without the former five-item, 20,000-character, or 1 MB archive limits. Existing
AES-GCM/Android Keystore storage and its filename are preserved, so the previously
saved entries migrate in place; storage remains local and excluded from backup.
The selected IME records clipboard change notifications while its keys are hidden,
and samples the current clipboard when opening a nonsecure editor. Password-field
and sensitive-clip exclusions remain. This cannot recover discarded entries or
changes missed while vvhisper is not selected/running; it is not an import of another
keyboard's private history. iOS's five-entry implementation is unchanged.

The unified clipboard/snippet strip uses a horizontal RecyclerView and creates
previews only for visible entries. Native scrolling owns non-leading rightward
pulls; only a pull at the leading edge dismisses the strip. Fresh verification codes
have an extra shortcut while their original clip remains available in the full list.

### Cursor app icon (2026-11-30)

The adaptive foreground and monochrome layer now use `drawable/vvhisper_cursor.xml`,
converted directly from the iOS Icon Composer foreground at
`../shared/vvhisper.icon/Assets/Voice Balloon.svg` (legacy filename). The original
path, tint, and bottom-edge crop are preserved; its 1024-unit canvas maps to the
adaptive icon's central 72 dp. The separate background is solid white. Normal and
round launcher icons reference the same adaptive resource; the legacy 192 px
fallback is rendered from the same foreground on white. iOS artwork is unchanged.

### Shared Chinese engine (2026-11-30)

Android now builds librime 1.17.0 from the same upstream commit used by iOS
(`33e78140250125871856cdc5b42ddc6a5fcd3cd4`). Source downloads are pinned by SHA-256
in `scripts/rime-sources.json`. Android's JNI bridge uses Rime's native candidate
indices, preserving selected segments, full-sentence conversion and abbreviations.
The platform UI remains native. English suggestions are unchanged.

The canonical dictionary/schema sources remain in `ios/Typing/Resources/Rime`.
`prepareRimeAssets` invokes the existing iOS dictionary compiler and packages those
exact compiled tables, schema, syllables and typo trie. Do not maintain a separate
Android Chinese dictionary or reorder candidates by SQLite frequency. The old
SQLite asset is retained for English/Pinyin disambiguation and emoji keyword lookup.
`PinyinRepair` mirrors iOS's one-slip and bounded multi-error search; speculative
suggestions never displace the first native candidate. No typing is sent over
the network.

Since 2026-12-25 the typing session uses the learning schema when **Learn My
Words** is on (default): chosen words are stored in `rime-user` under the
no-backup files directory and survive app updates. Repair probes use the static
schema and never learn. **Fuzzy Pinyin** selects the fuzzy schema. **Clear
Learned Words** erases the user dictionary before the next word. Its counter is
device-local and is not part of profile export. The Rime Ice mixed-word table is
copied into the user directory. **Sentence Prediction**
(on by default, 2026-12-28) uses the same 384 MB grammar model and octagram plugin
as iOS. The model is stored uncompressed in the APK and mapped in place by
`gram_asset.cc`, so it is not copied to app storage. Turning the switch off selects
the `_plain` schemas. The previous commit is context only while it is still directly
before the caret. The APK is about 466 MB.

Building requires the existing macOS/iOS Rime compiler dependency, Android NDK
27.0.12077973 and CMake 3.22.1. This personal build targets arm64-v8a (phone 0072).
Native logging is compiled out; dictionaries are compiled at build time, never
inside the keyboard. Source and dependency licenses are included in the assets.

Parity checks:

```sh
python3 android/scripts/verify-rime-reference.py
# Use --write only when deliberately refreshing fixtures after a shared engine/data change.
adb -s 23112154B000072 shell am instrument -w \
  -e class app.vvhisper.keyboard.RimeParityTest \
  app.vvhisper.keyboard.test/androidx.test.runner.AndroidJUnitRunner
```

The fixtures compare the first eight native candidates for 32 spellings against
the actual iOS XCFramework. Device tests also cover corrections, selection beyond
the first page, partial phrase selection and reset.
