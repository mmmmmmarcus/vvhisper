#!/usr/bin/env python3
"""Offline regeneration of the Store supplement. Pass the pinned Jieba dict.txt."""
import hashlib, json, sys
from pathlib import Path

root = Path(__file__).resolve().parents[1] / 'Typing/Resources'
rime, store = root / 'Rime', root / 'Store'
def checksum(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

source = Path(sys.argv[1])
if checksum(source) != '7197c3211ddd98962b036cdf40324d1ea2bfaa12bd028e68faa70111a88e12a8':
    raise SystemExit('Incorrect Jieba source')
base = rime / 'pinyin_simp.dict.yaml'
if checksum(base) != 'e341598343a0f0f2035bb1aafc34a7f3bb7887deeecb3f60796262aaa2983e6b':
    raise SystemExit('Incorrect PinyinIME dictionary')
readings = {}
for line in base.read_text().splitlines():
    fields = line.split('\t')
    if len(fields) == 3 and fields[2].isdigit():
        word, syllables, freq = fields
        if len(syllables.split()) == len(word):
            readings[word] = max((int(freq), syllables), readings.get(word, (-1, '')))
skip = set(readings)
local = [store/'everyday.dict.yaml', rime/'cn_dicts/vvhisper_design.dict.yaml', rime/'cn_dicts/vvhisper_tech.dict.yaml']
for table in local:
    skip.update(line.split('\t')[0] for line in table.read_text().splitlines() if '\t' in line)

def spell(word):
    # Prefer known multi-character pronunciations over individual readings.
    result = []
    while word:
        for n in range(min(len(word), 6), 0, -1):
            if word[:n] in readings:
                result.append(readings[word[:n]][1])
                word = word[n:]
                break
        else:
            return None
    return ' '.join(result)

extra = store / 'supplemental.dict.yaml'
with extra.open('w') as out:
    out.write('# Jieba words with PinyinIME readings. See dictionary-provenance.json.\n---\nname: supplemental\nversion: "1"\nsort: by_weight\n...\n')
    for line in source.read_text().splitlines():
        word, freq, _ = line.split()
        if word in skip or not 2 <= len(word) <= 10: continue
        pinyin = spell(word)
        if pinyin:
            out.write(f'{word}\t{pinyin}\t{min(9000,int(freq)*6)}\n')
            skip.add(word)
metadata = json.loads((rime/'dictionary-provenance.json').read_text())
manifest = {
    'sources': {
        'PinyinIME': 'https://github.com/rime/rime-pinyin-simp/tree/0c6861ef7420ee780270ca6d993d18d4101049d0',
        'Jieba': 'https://github.com/fxsjy/jieba/blob/67fa2e36e72f69d9134b8a1037b83fbb070b9775/jieba/dict.txt',
        'Jieba_sha256': checksum(source)
    },
    'grammar': metadata['grammar'],
    'files': {}
}
for f, license in [(base,'Apache-2.0'),(extra,'MIT and Apache-2.0'),(store/'mixed.txt','MIT'),
                   (rime/'PinyinSyllables.txt','Apache-2.0'),(rime/'EnglishWords.txt','MIT'),
                   (store/'vvhisper_lexicon.dict.yaml','MIT'),*((p,'MIT') for p in local)]:
    manifest['files'][str(f.relative_to(root))] = {'sha256':checksum(f),'license':license}
(store/'dictionary-provenance.json').write_text(json.dumps(manifest, indent=2)+'\n')
