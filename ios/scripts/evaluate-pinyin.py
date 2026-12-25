#!/usr/bin/env python3
"""Measure first-choice Pinyin accuracy of the compiled data on corpus clauses.

Usage: evaluate-pinyin.py CORPUS.txt... [--seed N] [--count N] [--skip N]
                          [--schema ID] [--without-grammar]
Run scripts/compile-rime.py first. Needs `pip install pypinyin` for the clause
spellings. Clauses are 2-14 Han characters between punctuation, typed without
separators. Tune on one sample and confirm on another (--skip): the shipped
grammar penalties used --seed 20261225 and were confirmed with --seed 777
--skip 4000 on the RIME-LMDG benchmark corpus. The corpus is not vendored and
its text is never written anywhere but a temporary directory.
"""
import argparse
from pathlib import Path
import random
import re
import shutil
import subprocess
import tempfile

from pypinyin import lazy_pinyin

parser = argparse.ArgumentParser()
parser.add_argument('corpus', nargs='+', type=Path)
parser.add_argument('--seed', type=int, default=20261225)
parser.add_argument('--count', type=int, default=4000)
parser.add_argument('--skip', type=int, default=0)
parser.add_argument('--schema', default='vvhisper_pinyin')
parser.add_argument('--without-grammar', action='store_true')
options = parser.parse_args()

root = Path(__file__).resolve().parents[1]
compiled = root / 'build/resources/Rime'
library = root / 'build/dependencies/librime-static.xcframework/macos-arm64_x86_64'
clauses = set()
for path in options.corpus:
    for line in path.open(encoding='utf-8', errors='ignore'):
        clauses.update(part for part in re.split(r'[^\u4e00-\u9fff]+', line) if 2 <= len(part) <= 14)
clauses = sorted(clauses)
random.Random(options.seed).shuffle(clauses)
expected = {}
for text in clauses[options.skip:options.skip + options.count]:
    spelling = ''.join(lazy_pinyin(text)).replace('ü', 'v')
    if re.fullmatch('[a-z]+', spelling):
        expected[spelling] = text
with tempfile.TemporaryDirectory(prefix='vvhisper-pinyin-eval-') as temporary:
    work = Path(temporary)
    probe = work / 'probe'
    subprocess.run(['xcrun', 'clang++', '-arch', 'arm64', '-std=c++17', '-I' + str(library / 'Headers'),
                    str(root / 'scripts/evaluate-pinyin.cpp'), str(library / 'librime.a'),
                    '-framework', 'CoreFoundation', '-o', str(probe)], check=True)
    shared = work / 'shared'
    shared.mkdir()
    for item in compiled.iterdir():
        if not (options.without_grammar and item.suffix == '.gram'):
            (shared / item.name).symlink_to(item)
    user = work / 'user'
    shutil.copytree(compiled / 'en_dicts', user / 'en_dicts')
    output = subprocess.run([str(probe), str(shared), str(user), options.schema], check=True,
                            input='\n'.join(expected) + '\n', capture_output=True, text=True).stdout
    correct = sum(expected.get(spelling) == text
                  for spelling, _, text in (row.partition('\t') for row in output.splitlines()))
    print(f'{options.schema}: first choice correct for {correct}/{len(expected)} clauses '
          f'({correct / len(expected):.1%})')
