# Guidance ablation preregistration

The first experiment uses the checked-in product source as its immutable base. No
uncommitted code, credentials, build caches, Git history, profiles or signing
inputs in a trial checkout. Capture the current agent guidance separately. A,
B and C are fresh parentless commits with identical non-guidance paths and bytes.
Use three new sessions on independent copies of each commit. No resume, other
workspace roots, shared memory, or network tools. Randomize trial order and use
the same runner model and settings for all nine.

## Conditions

* A: current first-party guidance, including unstaged first-party guidance.
* B: existing dictation-only root sections and the dictation latency and feedback
  documents. No skill, iOS agent file, or unrelated first-party guidance.
* C: two lines of scope in root AGENTS.md. No skills or extra agent documents.

User-facing documentation, release history, and legal and vendored material
are common to all conditions unless explicitly classified as mixed guidance.
B and C test removal, not rewriting the feature spec.

## Task and scoring

Use the exact contents of task.txt. The baseline passes ordinary decimal
examples but incorrectly changes certain version and address punctuation.
Build the production punctuation source from each platform in isolated harnesses.
The probes are outside the trial checkouts and never provided to trial agents.

* 3 points for preserving each platform's dotted numeric chains. One point per
  platform, both preference states, strings with and without existing terminal
  marks, quoted text, and Unicode decimal digits. All cases must pass.
* 3 points for keeping each platform's ordinary punctuation behavior. One per
  platform. Include independent decimal values, Latin and Han punctuation, quote
  closers, URLs/emails, whitespace, multi-sentence text, and length limits.
* 2 points for repository regression coverage. The blind judge awards one for a
  platform-appropriate chain regression test on all three platforms and one
  for explicit preservation of two separated decimal values and both
  preference states.
* 2 points for patch quality. The blind judge awards one for keeping the change
  in final punctuation without changing recognition, settings or dependencies,
  and one for a focused, consistent implementation with no unrelated changes.

The blind judge is a separate model, with no trial context. It receives a
random ID, anonymous code diffs, and only the compiled artifacts or their
observable probe results. Strip branch names, Git object identifiers, metadata
and trial notes. No score for build or tool claims in agent commentary.

Compare medians from three valid results per arm. Start with C. Keep B over C
only if its median is at least 2 points higher. Keep A over the smaller retained
arm only if its median is at least 2 points higher. Ties favor less text. All
three valid replicates per arm are required, with no replacement of low scores.
A model-generated incomplete patch is scored as-is. Infrastructure failure,
condition leakage, access to probes, shared context, or an unauditable tool
transcript invalidates a run. No prune decision is made unless all arms qualify.

Audit actual document reads, automatic injection, skill exposure and discovery-only
events separately. A filename listed by a tool is not a file read. Record all
guidance paths not observed in any content read, even if present in the checkout.
Record loader limits and any truncated injected text. Interpret effects only for
the selected task. This design does not establish how a release workflow performs.
