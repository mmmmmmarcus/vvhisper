# iOS → Android parity, 2026-12-02

This audit covers the current shipping keyboard direction, including the latest
Return-key and dictation-translation removals. The paused public-service/backend
work is excluded. Platform-native behavior remains native.

| Area | Android implementation |
|---|---|
| Settings | Voice Input: Polishing, Sentence Punctuation, Dictionary. On-screen Keyboard: System Keyboard Settings, Typing Settings, Snippet, Haptics. Keyboard Playground and Sync. Haptics and typing have separate pages. |
| Language key | Flat 120 ms carousel, selected language centered, inactive language 23.1 dp to one side, equal 14 dp labels and 45% inactive opacity; original hit target/width. Long hold opens Android's IME picker. |
| Key type | Letter, number and symbol keys share 21 sp. Function icons keep their own size. |
| Return | Both mini and full modes show paper plane for Send, return arrow otherwise. Field-specific accessibility labels/actions and action-key contrast remain. |
| Dictation | Original-language polishing only. No translation flag, prompt, extra timeout, hover highlight or translation haptic. Delete cancel and Return submission retain ownership guards. |
| English suggestions | Explicit selection only; Space and punctuation preserve typed spelling. Corrections/completions follow English Word Suggestions; Smart Spacing remains separate. |
| Snippets | Single owned `@` opens snippets; email/mention continuation stays literal. Exact case-insensitive abbreviation matches appear after the default candidate in English and Chinese. Selecting revalidates the record, field, context and composing revision, then inserts the entire content. Space never chooses a snippet. |
| Shortcut strip | Clips and snippets share the same pill renderer. No history/snippet launcher buttons. Clipboard items retain Android's existing unlimited local history. |
| Chinese engine | Shared pinned librime and iOS schema/dictionaries, native ordering, repairs, paging, phrase selection and reset. |
| Gestures | Mini/full pinch, held-space caret movement, Delete word/clear gesture, Return line break, symbol alternatives, candidate expansion and quiet voice lighting retained. |
| Privacy | No bundled provider keys or user profiles. Imported local profile supplies credentials; existing encrypted snippet/clipboard stores and legacy credentials preserved. |

## Platform adaptations

- Android's Sync page offers profile import/export. It does not claim automatic
  iCloud sync, create a cloud account, or resume the paused backend deployment.
- Missing speech credentials use Android's recognition service. Availability and
  on-device/offline support depend on that service, unlike Apple's speech API.
- Android keeps its native emoji panel, autofill, input-method menu, haptics,
  landscape floating keyboard and wide-tablet layout.
- iOS microphone readiness/WebKit hosting, Full Access and Apple container
  permissions have no direct Android equivalent.

Build and device results are recorded in the delivery response; test speech uses
synthetic callbacks unless a live-microphone run is explicitly enabled.
