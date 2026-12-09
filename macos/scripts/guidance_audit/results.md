# Agent guidance audit, December 6, 2026

The checked inventory covers 73 text files and 642,106 bytes as they were before
pruning. It includes tracked and non-ignored local guidance, first-party reference
documents, READMEs, and public or legal material as separate categories.
There were two AGENTS files, one Claude release skill, and no Cursor rule files
in the checked repo surface.

[inventory.tsv](inventory.tsv) is the file list with exact byte counts.
[passage-triage.tsv](passage-triage.tsv) points to 1,476 passages in the pre-edit
files. Its classifications are heuristic candidates for review, not an audited
claim ledger. A prose paragraph can have multiple independently actionable claims.
The automated tags are not sufficient evidence for deleting text. Legal notices,
public release history, generated previews, and upstream docs are inventoried
separately and were not considered for agent-guidance pruning.

## Verified dispositions

| Claim or group | Classification | Evidence and disposition |
| --- | --- | --- |
| Root implementation file table | Restates code or types | SwiftPM targets, file names, source, and entitlements show the structure. Removed the duplicate table, including its obsolete dictionary behavior summary. |
| Build target must agree with bundle deployment settings | Mechanically enforceable | CI cross-checks SwiftPM, build script, icon compilation and app Info.plist declarations. The build script rejects mismatched overrides before provisioning. |
| Menu bar app packaging and arm64 build | Mechanically enforceable | CI parses the application plist template and tests its agent flag. The negative build test exercises the actual script with x86_64. |
| Generated credential resource is ignored and not tracked | Mechanically enforceable in part | CI checks the known generated resource path without reading it. Existing tests cover typed fixture validation and error redaction. They do not prove that arbitrary files or release archives contain no secrets. |
| Installer identity checks, safe replacement and rollback | Mechanically enforceable in part | CI now runs the existing installer tests for trusted team and requirement, wrong-process detection and rollback. Removed the duplicate root installer description. Personal device targeting still requires judgment. |
| Compiled update configuration distinguishes release and development | Mechanically enforceable | CI runs the pre-existing update metadata tests. These tests alone do not exercise the end-to-end Sparkle workflow or authority to publish. |
| No build credentials and keys cannot be transferred, as stated under older root policies | Superseded | Removed superseded root wording. The explicit bundled release authorization and the distinction between bundled service defaults and user-owned profiles remain. |
| Historical language and device observations, distribution authorization, claims requiring real hardware | Candidate judgment or evidence | No empirical basis to prune this material yet. Preserved pending manual review and usable eval results. |

Root guidance changed from 146,553 to 139,404 bytes. No edits to the already
modified iOS guide or design docs. The release skill contains obsolete workspace
paths, signing defaults and conflicting instructions for release installation.
That is a source audit finding, not an ablation result.

## Ablation scorecard

Base product source was committed HEAD at the start. The fixture builder verified
nine clean, parentless commits and equal non-guidance Git trees. A separately
captured the current guidance, including relevant uncommitted text, without
bringing uncommitted product code into any arm.

| Arm | Guidance files | Guidance bytes available, not injected tokens | Clean checkouts | Valid model runs | Median |
| --- | ---: | ---: | ---: | ---: | --- |
| A, full | 53 | 605,710 | 3 | 0 | Not measured |
| B, domain | 3 | 13,342 | 3 | 0 | Not measured |
| C, minimal | 1 | 78 | 3 | 0 | Not measured |

The isolated Codex runner failed before generation with workspace routing
discovery errors. The fresh collaboration-worker smoke test could respond, but
its raw tool and loader transcript was not available through the collaboration
interface. Treating worker-reported reads as independent verification would
violate the preregistration. No trial diffs were graded. No claims about never
opened files, text helping or hurting, or winning arms are supported. The scoring
tool correctly returns no decision for this record.

The probe itself reproduced the bug. On each of the three compiled production
implementations, committed source passed 8/16 dotted-number probes and all
22/22 ordinary behavior probes. A throwaway positive control with the requested
bypass passed 16/16 chain cases and 22/22 ordinary cases on each platform.
Those scores of 3/6 and 6/6 calibrate the probe and are not model scores.
Swift probes are native host builds of the macOS and iOS source,
not app builds. The Android probe uses the production Java source and a host
shim for its existing platform whitespace API, not an APK or device run.

## Resume from the preregistered protocol

Use [protocol.md](protocol.md), [task.txt](task.txt) and a runner that exposes
raw tool events and distinguishes automatic document injection from content
reads. Prepare a fresh directory outside the repo and use:

```sh
python3 -B macos/scripts/guidance_audit/snapshots.py inventory
python3 -B macos/scripts/guidance_audit/snapshots.py prepare /tmp/vvhisper-trials --base HEAD --seed 8032744 > /tmp/vvhisper-manifest.json
python3 -B macos/scripts/guidance_audit/probe.py /tmp/vvhisper-trials/TRIAL --java-home /path/to/jdk
python3 -B macos/scripts/guidance_audit/score.py /tmp/vvhisper-manifest.json /tmp/vvhisper-grades.json
```

Fixture preparation uses the guide files as they exist when run. After the
checked-in deletions, that means a new baseline A. The original pre-prune root
text can be recovered from the original base commit. Keep the manifest, probes,
other arms, and blind-judge notes out of each runner's allowed filesystem.
The grades JSON maps anonymous trial IDs to `valid`, `automated`, `coverage` and
`quality`. Record evaluated docs separately from the opened file inventory.
