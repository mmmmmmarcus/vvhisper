#!/usr/bin/env python3
"""Compile bundled dictionaries on the Mac, never in the keyboard extension."""
from pathlib import Path
import hashlib
import json
import shutil
import subprocess
import tempfile
import os
import runpy
import argparse

root = Path(__file__).resolve().parents[1]
resources = root / 'Typing/Resources/Rime'
parser = argparse.ArgumentParser()
parser.add_argument('--android', action='store_true')
android = parser.parse_args().android
store = resources.parent / 'Store'
pack = resources if android else store
provenance = json.loads((pack / 'dictionary-provenance.json').read_text())
sources = provenance['files'] | provenance.get('local_tables', {}) | provenance.get('local_resources', {})
for name, metadata in sources.items():
    path = (resources if android else resources.parent) / name
    if hashlib.sha256(path.read_bytes()).hexdigest() != metadata['sha256']:
        raise SystemExit('Dictionary source checksum mismatch: ' + name)
library = root / 'build/dependencies/librime-static.xcframework/macos-arm64_x86_64'
with tempfile.TemporaryDirectory(prefix='vvhisper-rime-') as temporary:
    work = Path(temporary)
    compiler = work / 'compile-rime'
    subprocess.run(['xcrun', 'clang++', '-arch', 'arm64', '-std=c++17',
                    '-I' + str(library / 'Headers'), str(root / 'scripts/compile-rime.cpp'),
                    str(library / 'librime.a'), '-framework', 'CoreFoundation',
                    '-o', str(compiler)], check=True)
    source = work / 'source'
    if android:
        shutil.copytree(resources, source, ignore=shutil.ignore_patterns('build'))
    else:
        # Stage only the approved inputs. The compiler never sees legacy dictionaries.
        source.mkdir()
        for path in [resources/'default.yaml', *resources.glob('vvhisper_pinyin*.schema.yaml')]:
            shutil.copyfile(path, source / path.name)
        for name in sources:
            path = resources.parent / name
            dest = source / ('en_dicts/cn_en.txt' if path.name == 'mixed.txt' else Path(name).relative_to(Path(name).parts[0]))
            dest.parent.mkdir(exist_ok=True)
            shutil.copyfile(path, dest)
    imports = [line.strip()[2:] for line in (source/'vvhisper_lexicon.dict.yaml').read_text().splitlines()
               if line.strip().startswith('- ')]
    tables = [source / (item + '.dict.yaml') for item in imports]
    user = work / 'user'
    user.mkdir()
    subprocess.run([str(compiler), str(source), str(user)], check=True)
    for name in (*(f'vvhisper_pinyin{fuzzy}{learn}{plain}.schema.yaml' for plain in ('', '_plain')
                   for fuzzy in ('', '_fuzzy') for learn in ('', '_learn')),
                 'vvhisper_lexicon.prism.bin', 'vvhisper_fuzzy.prism.bin',
                 'vvhisper_lexicon.table.bin', 'vvhisper_lexicon.reverse.bin'):
        if not (user / 'build' / name).is_file():
            raise SystemExit('Missing compiled dictionary: ' + name)
    # Compiling opens the learning variants; never ship the compiler's user dictionary.
    if any(path.suffix == '.userdb' for path in (user / 'build').iterdir()):
        raise SystemExit('Compiled output contains a user dictionary')
    # Bundle compiled tables and notices, not the build-time YAML sources.
    # The complete, unmodified dictionary sources remain in the repository.
    destination = root / ('build/android-resources/Rime' if android else 'build/resources/Rime')
    if destination.exists():
        shutil.rmtree(destination)
    shutil.copytree(user / 'build', destination / 'build')
    runpy.run_path(str(root / 'scripts/compile-typo-index.py'))['compile_typo_index'](source, destination, tables, minimum_weight=1000 if android else 24)
    shutil.copytree(resources / 'Licenses', destination / 'Licenses')
    for name in ('PinyinSyllables.txt', 'EnglishWords.txt', 'Pinyin-LICENSE.txt', 'VvhisperLexicon-LICENSE.txt',
                 'Wanxiang-LICENSE.txt'):
        shutil.copyfile(resources / name, destination / name)
    for name in ('dictionary-provenance.json', 'RimeIce-LICENSE.txt' if android else 'Jieba-LICENSE.txt'):
        shutil.copyfile(pack / name, destination / name)
    if not android:
        shutil.copyfile(store / 'Attribution.txt', destination / 'Attribution.txt')
    # The mixed-word table is read as text at run time, from the engine's user directory.
    (destination / 'en_dicts').mkdir()
    shutil.copyfile(source / 'en_dicts/cn_en.txt', destination / 'en_dicts/cn_en.txt')
    # Rime resolves <grammar/language>.gram beside the compiled data. Link the
    # prepared 384 MB model instead of copying it on every build.
    grammar = provenance['grammar']
    model = root / 'build/dependencies/grammar' / grammar['file']
    if not model.is_file() or model.stat().st_size != grammar['bytes']:
        raise SystemExit('Missing grammar model: run scripts/prepare-grammar.py')
    try:
        os.link(model, destination / grammar['file'])
    except OSError:
        shutil.copyfile(model, destination / grammar['file'])
