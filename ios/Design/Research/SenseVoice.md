# Archived iOS local recognition experiment

Removed in build 27 at the owner’s request after device UX testing. iOS uses
cloud recognition only. The notes below describe retired builds, not current behavior.

# SenseVoice iOS experiment — build 24

Voice Input → Recognition Model offers the existing Cloud Recognition path and
SenseVoiceSmall (on device, experimental). Cloud remains the default. Download the
~240 MB model in the containing app before selecting SenseVoice. Model artifacts
are pinned to FluidInference revision 74bdbe74b2258f25b5400db72f6cbfbef7c74ded,
verified by size and SHA-256, atomically staged in App Group storage and excluded
from backup. No model download occurs during dictation. The build contains model
notices and adapter attribution, not the model weights.

The keyboard consumes its existing 16 kHz PCM; no second microphone opens.
SenseVoice uses the INT8 Core ML encoder on the Neural Engine and FP32 CPU
preprocessing. It processes sequential segments of at most six seconds, preferring
quiet boundaries after four seconds. Each sample is consumed once. Segment cuts
may affect word accuracy; this experiment does not provide token-level streaming.
Cancellation and document ownership guards continue to govern text insertion.
Optional text-only polishing and dictionary correction remain available; selecting
SenseVoice never implicitly enables cloud ASR or substitutes Apple recognition.

Before loading, the extension checks its own available process allocation budget
using os_proc_available_memory. It requires 384 MiB of remaining allowance as a
conservative experimental admission threshold. This is NOT a measured iPhone peak
or a guarantee against termination. Many iOS keyboard extensions will not meet it.
In that case recording does not start, the user gets an explicit memory message,
and must choose Cloud Recognition. A normal app's available memory is not evidence
that a keyboard extension can load the model. Models are released on cancellation
or completion; no idle microphone, background host process or persistent model is
introduced.

Validation: automated tests cover provider routing without cloud requests, memory
rejection before capture, optional polishing, and rejection of late cancelled
inference. Simulator tests do not establish physical-device Neural Engine accuracy,
peak memory, thermal behavior or battery cost. TestFlight availability likewise does
not establish App Review acceptance or device performance.

Build validation on 2026-12-05: the full simulator run executed 468 tests; 466
passed initially. The expected Settings row-count assertion was updated and its
suite rerun successfully. Thirteen focused tests passed after the fixes. The
profile-import test could not access App Group storage in the unsigned simulator
and remains unverified there. New source compiled with strict concurrency checks;
pre-existing ClipPillStrip actor-isolation warnings remain unrelated to this change.

Release evidence: signed 0.1.0 (24) archive succeeded; both app and extension carry
team Q9MD524YL5 and group.com.vvhisper.ios. Xcode export/upload succeeded on
2026-12-05 at 23:55 Pacific; Apple reported “Uploaded package is processing.”
Processing completion, tester availability and external beta review are not yet
verified. The upload is not marked internal-testing-only.

## Build 25: persistent background model download

Model transfers are now owned by the application singleton, not the model settings
page. A stable background URLSession schedules all missing artifacts together,
continues when the app is suspended, and reconnects on launch. AppDelegate handles
background completion events. All transfer bookkeeping and hash verification are
serialized off the main thread. Verified files and download intent persist in
App Group storage with after-first-unlock protection and backup exclusion.
Retries use URLSession resume data when provided (including HTTP 206 responses),
with a bounded retry budget; completed files are verified and reused on relaunch.
The UI displays bytes, progress, waiting-for-connectivity and retry status.
Leaving the page no longer cancels work; Cancel Download is the only page action
that cancels. Explicit cancellation retains completed files. iOS controls background
scheduling; force-quitting the app can stop system transfers until it is reopened.

Build 25 validation: 17 targeted iOS tests passed; a final four-test download
suite rerun also passed after the HTTP-resume handling fix. A full 235,373,118-byte
encoder download from the pinned source completed on the Mac, resumed with HTTP
206 after the test timeout, and matched the pinned SHA-256. This checks source and
resume support, not physical iPhone background scheduling. That remains for device
testing in TestFlight.

Release: build 0.1.0 (25) archive/signature checks passed for app and keyboard,
including the shared App Group entitlement. App Store Connect accepted the upload
on 2026-12-06 at 00:47 Pacific, with no upload errors or warnings. Apple reported
processing; tester availability is not yet confirmed.

## Build 26: foreground host recognition and explicit keyboard handoff

Cloud keeps its existing direct keyboard capture/session implementation, usable
while the containing vvhisper app is backgrounded. SenseVoice no longer attempts
model loading in the extension. A keyboard hold opens a nonce-validated host URL;
the user taps Start Recording in the host. Voice Input → Recognition Model also
provides Record with SenseVoice. The host uses the existing bounded audio capture,
SenseVoice stream, optional text-only polishing and sentence punctuation.

Loss of active state stops capture; entering background or leaving the recording
screen cancels unfinished work. There is no background-audio entitlement, idle mic,
automatic app return, or automatic insertion after switching apps. Completed text
is shared in a protected, backup-excluded App Group file offered for ten minutes; stale files are removed on the next keyboard read.
The keyboard offers Insert dictation in full and mini modes, using current editor
and typing-generation guards. Recent Dictation remains the recovery path.

The 384 MiB admission threshold now applies in the main app. It remains a
conservative guard, not an iPhone memory measurement. Physical-device microphone,
Neural Engine performance and cross-app round-trip acceptance remain unverified.

Build 26 validation: 68 focused simulator tests passed, covering cloud/local
routing, polishing, model downloads, editor/typing guards, foreground stop,
background cancellation and rejection of late local results, activation nonce
validation, handoff expiry, and explicit mini-keyboard insertion. The initial run
also reproduced the existing profile-import test failure because the unsigned
simulator has no App Group entitlement; that test was excluded from the final run.
No physical iPhone performance or cross-app microphone test is claimed.
The signed 0.1.0 (26) archive and deep signature checks passed. App and extension
retain their identifiers and have no background-audio mode.

App Store Connect accepted build 0.1.0 (26) on 2026-12-06 at 10:53 Pacific;
Xcode reported Upload succeeded / EXPORT SUCCEEDED and package processing.
TestFlight processing completion and tester availability are not yet confirmed.

## Build 27: local recognition removed

Following device testing, the owner chose the existing direct cloud keyboard flow.
Removed the model picker, download manager, Core ML adapter linkage/resources,
local inference streams, host recording screen and result handoff UI/IPC. Removed
Apple on-device fallback and its speech permission request/usage descriptions too.
Cloud capture, streaming, final polishing, dictionary, punctuation and editor guards
remain. Missing cloud setup now fails before capture rather than selecting local ASR.

Upgrade-only RetiredModelCleanup reconnects to the retired background session and
invalidates/cancels it, then removes the model directory (including partial downloads
and transfer state) and handoff result. Foreground cleanup retries file removal.
The saved model selection is removed; cloud routing ignores it even before host launch.
Cleanup preserves profiles, credentials, settings, snippets and dictation history.
macOS local recognition is unaffected by this iOS-only removal.

Validation: 70 focused simulator tests passed with no failures, covering cloud
recognition, cancellation/polishing, text guards, settings and scoped/idempotent
cache removal. The existing profile-import test remains excluded because unsigned
simulators cannot access its App Group. The polishing-cancellation test now waits
for transport startup with a bounded delay rather than relying on scheduler yields.
Signed archive 0.1.0 (27) passed signature checks for the app and keyboard.
Archive inspection confirmed no SenseVoice/Core ML model resources and no
NSSpeechRecognitionUsageDescription in either bundle.
App Store Connect accepted build 27 on 2026-12-06 at 11:25 Pacific. Xcode reported
Upload succeeded / EXPORT SUCCEEDED; the archive receipt records uploaded build 27.
Apple package processing and TestFlight tester availability remain pending.
