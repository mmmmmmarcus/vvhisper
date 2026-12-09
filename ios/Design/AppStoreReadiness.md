> Status update (build 27): local recognition and host recording were removed at
> the owner’s request. Apple fallback/local-speech proposals below are historical
> and are not part of the current iOS implementation or plan.

# App Store readiness — 2026-12-01

Status: proposed architecture; not implemented or deployed. Scope: iOS public product.

## Current evidence

The build contains no provider credentials, but runtime cloud dictation still requires credentials imported from a readable version-2 JSON profile. Apple hosts link a user-selected iCloud Drive file; this is file coordination, not native CloudKit sync. VoiceHost.enable checks for a Seed key. KeyboardViewController creates WebAudioCapture and KeyboardVoiceSession in the extension. WebAudioCapture records through a near-invisible WKWebView. No native Apple speech fallback exists in the iOS flow.

## Proposed product

- No provider/key/import-file setup for ordinary users.
- Native iCloud sync using a CloudKit private database for profiles, dictionary, snippets and preferences. Host owns sync and publishes a protected App Group cache for the keyboard. Typing and local edits remain usable without iCloud. Do not sync credentials, clipboard history, dictated text or telemetry.
- Preserve multiple profiles, profile selection and creation. Sync states: off, syncing, up to date, offline/pending and actionable error. Account changes must not merge one user's cache into another account. Use stable record IDs, versioned data, deletion tombstones and explicit conflict handling; test concurrent edits and deletions.
- Migrate only an allowlisted set of settings from legacy JSON after user initiation. Never upload its credentials or silently overwrite/delete the original file or legacy Keychain entries. Keep public sync serialization separate from legacy credential-bearing serialization.
- Provider keys remain in backend secret storage. Client uses short-lived, scoped sessions; backend validates identity, App Attest where supported, expiry, replay protection, concurrency, request size and usage limits. App Attest supplements authentication and quotas. Backend relays ASR and polishing; never returns provider keys. No audio/transcript/credential logging by default. Define provider retention, region, rotation and emergency revocation before release. No backend service, cost commitment or deployment has been selected.
- Apple on-device recognition fallback for supported locales/devices. Verify availability and permissions before starting. Require local recognition; never silently send audio to Apple as a supposed offline fallback. If unsupported, preserve best cloud text or show an actionable failure. Keep cancellation, ownership, exact-once commit, punctuation and bounded latency behavior. Disable cloud polishing when offline. Evaluate current Speech APIs and downloadable assets against the supported OS/device matrix before choosing implementation.

## Recording-flow decision is a release gate

Apple's current custom-keyboard documentation states no microphone access, including with open access. Review guideline 4.4.1 also prohibits launching other apps besides Settings. Therefore the existing WebKit technique is not a documented App Store foundation; internal TestFlight upload is not proof of review approval. Apple local ASR does not remove this capture restriction.

Conservative v1: user opens the host app to dictate, then explicitly copies/shares the result; keyboard provides typing, candidates and snippets. Do not replace the current recording experience without agreement because this materially changes the product. Any alternative keyboard-integrated capture design needs documented API support and review clarification, without promising approval or relying on automatic host launch/return.

## Implementation order and acceptance

1. Agree recording UX and whether to operate a backend; select service, region and usage model before deployment.
2. Implement secret-free public configuration/migration and native private iCloud sync. Verify fresh install, offline edits, two-device conflicts, account change and schema promotion to production.
3. Implement host recording and local speech with device tests for Chinese/English, unavailable assets, denied permissions, interruptions, cancellation and no duplicate insertion.
4. Integrate authenticated backend ASR/polishing and bounded fallback. Test service outage, auth failure, quota, abuse limits and key rotation.
5. Audit privacy disclosures/manifest and SDK declarations, public API usage, licenses, deletion behavior, support/privacy URLs and purchase design if monetized. Verify keyboard without Full Access and networking. Test on physical devices and submit accurate review notes describing microphone and data flows.

## Sources checked

- https://developer.apple.com/documentation/uikit/configuring-open-access-for-a-custom-keyboard
- https://developer.apple.com/app-store/review/guidelines/ (4.4.1, 2.5.1)
- https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition
- https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition
- https://developer.apple.com/documentation/cloudkit/ckcontainer/privateclouddatabase
- https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server
