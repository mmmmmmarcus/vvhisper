# iOS typed keyboard references and dependencies

The keyboard UI and integration are vvhisper code. Design references:
- Hamster (MIT from v2.1.0): https://github.com/imfuxiao/Hamster
- Cantoboard (interaction reference, no source copied): https://github.com/Cantoboard/Cantoboard

## Engine

Rime 1.17.0 (BSD-3-Clause), packaged by ghostflyby/librime-xcframework,
release `1.17.0-pack.10.0.0`. `scripts/prepare-rime.py` pins the archive SHA-256
`9e9923112ee9cee9bb53c25b41e51a2d7ea2ab3d91f34c7c99682224a23718ac`.
Source and build scripts: https://github.com/ghostflyby/librime-xcframework/tree/1.17.0-pack.10.0.0
Upstream: https://github.com/rime/librime/tree/1.17.0
Full engine/dependency notices and build metadata are retained and bundled in
`Typing/Resources/Rime/Licenses/`.

## iOS dictionary

The iOS compiler stages only the tables named in
`Typing/Resources/Store/dictionary-provenance.json`. The base dictionary is
[Rime pinyin_simp](https://github.com/rime/rime-pinyin-simp/tree/0c6861ef7420ee780270ca6d993d18d4101049d0)
from Android PinyinIME (Apache 2.0). The source is unmodified. The syllable
list, compiled tables and spelling trie are generated resources.

`supplemental.dict.yaml` uses
[Jieba](https://github.com/fxsjy/jieba/blob/67fa2e36e72f69d9134b8a1037b83fbb070b9775/jieba/dict.txt)
(MIT, copyright 2013 Sun Junyi). To reproduce, download that exact dict.txt
and run `python3 scripts/prepare-store-words.py /path/to/dict.txt`.
The script checks both upstream hashes, filters duplicate entries, derives
syllables from PinyinIME and scales word frequencies. Mixed text, everyday
phrases, design and technical glossaries and English hints are authored for
vvhisper (MIT). The extension carries the applicable notices and licenses
alongside the compiled data. Android has a separate legacy build directory.

English frequencies are an adapted ASCII and contraction subset of
[FrequencyWords](https://github.com/hermitdave/FrequencyWords), Hermit Dave
and contributors, derived from OpenSubtitles2018. The data adaptation is
distributed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).
See `Shared/EnglishFrequencies-LICENSE.txt`.

## Grammar model

Sentence ranking on iOS and Android uses the Wanxiang n-gram model `wanxiang-lts-zh-hans.gram`
from [amzxyz/RIME-LMDG](https://github.com/amzxyz/RIME-LMDG) (release `LTS`, asset
dated 2026-12-22), by amzxyz, licensed CC BY 4.0, unmodified. The full license is
bundled as `Typing/Resources/Rime/Wanxiang-LICENSE.txt`. `scripts/prepare-grammar.py`
downloads it at build time and verifies SHA-256
`f524299e34277883f36068ec2cd036bac91d16656c39f66279c91408aa0a742b`; the file is not
committed. It is read by the bundled librime-octagram plugin (BSD-3-Clause, listed in
`Licenses/`). The Android package
includes the same file and plugin.

## Local keyboard-return experiment

The Debug-only containing-app observer was informed by the UIKit event path
reported in [OpenWhispr's HostAppObserver.swift](https://github.com/OpenWhispr/openwhispr/blob/main/openwhispr-mobile/modules/app-group-storage/ios/HostAppObserver.swift).
vvhisper implements its own bounded Objective-C observer and nonce-validated
handoff coordinator; no OpenWhispr source is bundled. The unsuccessful
KeyboardHostBundleID extension hook was removed. Release excludes the observer
and private app-return implementation.

## Keyboard artwork

The emoji key uses an original monochrome vvhisper face. Fonts and system
symbols resolve at runtime on iOS. No community keyboard SVG or password
manager mark ships in the iOS asset catalogs.

## Unicode emoji data

`Shared/EmojiCatalog.json` is derived from the fully-qualified sequences in
[Unicode Emoji 16.0 emoji-test.txt](https://unicode.org/Public/emoji/16.0/emoji-test.txt).
Source SHA-256: `24f0c534e86cf142e2496953e8f0e46a3e702392911eddcd29c6cced85139697`.
Copyright Unicode, Inc. Distributed under the Unicode License V3, bundled at
`Shared/Unicode-Emoji-LICENSE.txt`. The panel renders Apple's system emoji font;
no Apple glyph images or fonts are bundled.

`Shared/EmojiKeywords.json` contains English and Simplified Chinese emoji names
and keywords from [Unicode CLDR 47.0.0](https://github.com/unicode-org/cldr-json/tree/47.0.0),
restricted to the bundled emoji catalog. The Unicode License V3 above applies.
`Shared/EmojiKeywords-Provenance.json` records source URLs and SHA-256 hashes;
`scripts/prepare-emoji-keywords.py` regenerates the index and its small preferred
everyday-symbol ordering. The keyboard performs matching locally.
