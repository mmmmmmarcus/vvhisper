# User-owned JSON profiles

Version 2 uses `format: "vvhisper"`, `version: 2`, `settings`, `credentials`, and
`profile`. No provider keys are bundled in the app. On iOS and Android, enter keys in
Voice Input → API Keys or import a profile to enable cloud dictation. Key fields
load existing profile values and save to the same local cache used by sync/export. Legacy Keychain/Keystore entries remain untouched.

- `credentials`: `seedASR`, `polishing`, `openAI`, `computerUse` (optional strings).
- `settings`: `polishDictation`, `sentencePunctuation` (optional booleans).
- `profile.dictionary`: ordered array of words, used as recognition hints.
- `profile.snippets`: saved snippet records shared by the mobile apps.
- `profile.macos`, `profile.ios`, `profile.android`: platform preferences.
- `profile["ios.file.keyboard-settings.json"]`: iOS keyboard preferences.

JSON is readable and includes API keys. Store it privately; do not attach it to
issues or commit it. Apple apps cache it locally with filesystem protection; the
iOS keyboard reads the protected App Group cache. Android stores its cache in
app-private, no-backup storage. Device pairing identifiers, permissions, runtime
state, clipboard/transcription histories and timing records are not a profile.

Choose Sync and Transfer → Link Existing File on Mac/iOS and select the same file
in iCloud Drive. The host checks every 15 seconds while running. The keyboard
uses the last imported cache offline. Concurrent edits to the same field pause
sync for a Keep This Device / Keep File choice. File writes coordinate with the
provider and reject changed bytes. iCloud delivery is asynchronous; the iOS host
must be opened to receive updates. Disconnect keeps both local settings and file.

Android uses Import JSON profile / Export JSON profile through the system file
picker. Missing fields preserve current values. Other platforms' profile sections
are retained. Existing encrypted v1 documents remain supported by the crypto API;
the new profile UI selects readable JSON and does not prompt for a password.

To migrate a Mac installation, run `scripts/export-user-profile.py DESTINATION`
from `macos/`. It reads current preferences and the old installed private build's
keys (with local Keychain fallback), writes mode 0600 and refuses overwrite. No
credentials are printed. The exported file is never a build input.
