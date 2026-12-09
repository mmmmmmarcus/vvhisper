# Local speech model choices

Settings → Dictation → Service offers SenseVoiceSmall, Parakeet TDT 0.6B v3,
OpenAI and Seed ASR. Apple, WhisperKit and Qwen are removed from the picker.
Their legacy saved selections migrate to SenseVoiceSmall on load. Other settings,
credentials and downloaded model caches are preserved.

SenseVoice supports Chinese and mixed Chinese/English speech. Parakeet v3 supports
English and European languages, **not Chinese**, and uses Core ML through FluidAudio.
Streaming Output defaults on for both local models. It periodically recognizes
the growing recording and shows the stable prefix shared by successive results.
Only one preview runs at a time; intermediate snapshots are coalesced rather than
queued. Cadence is about 0.5 seconds for short holds, adapting up to 5 seconds for
a five-minute hold. First visible words require agreement between two previews.
This is incremental batch recognition, not a native streaming decoder.

A complete fresh transcription after release replaces the draft, followed by
optional polishing. Preview errors are quiet; final failures keep the draft and
show a compact notice. Cancellation discards late results. Local inference is
serialized across holds, and previews never queue ahead of final recognition.
Turn Streaming Output off to transcribe only after release. Both modes reuse polishing, punctuation,
cancellation and insertion. Disable Polish Dictation for fully local processing;
dictionary correction is part of cloud polishing.

Choose Download once for Parakeet (~483 MB). Weights are not bundled. Downloads
are pinned by revision, size and SHA-256 in Resources/LocalASR/parakeet.json,
staged privately and verified before installation. Recognition never downloads.
Cache: `~/Library/Application Support/VibeRemote/LocalASR/parakeet/<revision>`.
A cached model prepares when selected. Cancel stops transfers; synchronous Core ML
work finishes its current operation before cancellation returns.

Qwen's inference runtime, MLX dependencies, Metal packaging and download manifest
were removed. Its old raw preference remains readable only for migration.
Previously downloaded weights are left untouched.

Optional local Parakeet inference verification:

```
VVHISPER_ADDITIONAL_ASR_FIXTURES=/path/to/fixtures swift test --filter AdditionalLocalASRTests
```

The fixture folder contains native-fixtures.json entries with model, file and
expected substring fields, and 16 kHz mono WAV recordings. Real microphone
acceptance remains separate from these synthetic recordings.

Removal verification: 477 tests passed (one pre-existing skip), including local
SenseVoice and Parakeet inference, with strict-concurrency flags. The signed
development build was installed and the four-service picker was verified.

## Polishing model comparison

Settings → Dictation → Polishing Model selects Doubao Seed 2.0 Mini (default) or
Gemini 3.5 Flash-Lite. The selection is latched with each hold, independently of the
recognition model and the Polish Dictation switch. Both use the same text-only
instructions, structured dictionary, complete JSON validation, deadline and editing
cancellation. Short-text skipping remains unchanged. Gemini uses Google's OpenAI-compatible
endpoint with minimal reasoning and a separate `gemini` credential in the version-2
profile. Its key can be saved in the Dictation pane; existing Doubao credentials remain
untouched. No audio is sent to either polisher. Gemini requires a Google AI Studio key.

API references: https://aistudio.google.com/docs/openai and
https://aistudio.google.com/docs/models/gemini-3.5-flash-lite .
