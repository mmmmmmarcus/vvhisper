# SenseVoiceSmall local dictation

Settings → Dictation → Service → **SenseVoiceSmall (On Device)**.
Choose Download once (~450 MiB). Downloading and initial Neural Engine preparation
are separate phases, both cancellable; Core ML specialization may finish its current
operation before cancellation returns. A cached model prepares when selected in Settings.
Recognition itself never downloads models or sends audio to a service.

Streaming Output previews stable text during a hold and runs a fresh complete
transcription after release; it can be disabled for release-only dictation. See
[local preview behavior](LocalASR.md). Recognition uses automatic language detection and
Chinese/English switching. It reuses existing Mac microphone, Siri Remote and
Soundcore recording, hold ownership, cancellation, insertion, punctuation and
polishing. **Polishing remains a cloud request when enabled**; disable Polish Dictation
for fully local recognition/finalization (dictionary correction is then disabled too).

## Implementation

- `SenseVoiceDictation.swift`: actor-owned Core ML frontend (CPU), FP16 encoder
  (CPU + Neural Engine), stride-aware finite-checked CTC decoding. Model metadata
  and audio-event tags never become inserted text. No Python, service or FluidAudio
  package dependency. The adapter follows the Apache-2.0 FluidAudio tensor contract;
  attribution/license ship in the application resource bundle.
- `SenseVoiceModelCache.swift`: explicit revision and SHA-256/size manifest. Downloads
  stage separately and install only after complete verification; failed/cancelled
  transfers are removed. A missing/damaged model asks for Settings setup rather than
  starting a download during dictation. Existing user profiles/keys are not read by
  the local provider.
- Cache: `~/Library/Application Support/VibeRemote/SenseVoiceSmall/<revision>/`.
  Weights are not bundled. Core ML's specialization cache is managed by macOS.
- The export accepts at most 1800 feature frames (~108 seconds). Longer holds are
  divided into <=80-second chunks, preferring a quiet boundary in the final ten
  seconds. All samples are retained. If speech has no pause, a boundary may still
  split a word; this is not a streaming recognizer.

## Verification

Pure tests cover persisted provider settings, credential independence, CTC blank/
repeat behavior, invalid logits, feature bounds, long-hold coverage, corrupted model
files, cancellation, and compact notifications. The optional local integration test
compares all 16 prior synthetic benchmark recordings with the benchmarked Core ML
outputs, without downloading or using cloud recognition:

```sh
VVHISPER_SENSEVOICE_FIXTURES=/path/to/benchmark swift test --filter SenseVoiceTests
```

The comparison corpus is synthetic, not a substitute for real microphone acceptance.
Real-speaker Chinese/mixed-language accuracy and live input into other apps remain
separate acceptance checks.

Validated on 2026-12-05: the full macOS suite completed 473 tests (one skipped,
zero failures), including exact output matches for all 16 local benchmark clips.
The strict-concurrency build passed without warnings. The signed development build
was installed through `install.sh`; release updates remain disabled.
