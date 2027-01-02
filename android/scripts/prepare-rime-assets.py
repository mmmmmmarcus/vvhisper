#!/usr/bin/env python3
"""Compile with the iOS toolchain, then package the exact same Rime data."""
from pathlib import Path
import os, subprocess, sys, shutil, hashlib, json
root=Path(__file__).resolve().parents[2]
for script in ('prepare-rime.py','prepare-grammar.py','compile-rime.py'):
    subprocess.run([sys.executable,str(root/'ios/scripts'/script)] + (['--android'] if script == 'compile-rime.py' else []),check=True)
output=Path(sys.argv[1]); output.mkdir(parents=True,exist_ok=True)
destination=output/'Rime'
if destination.exists(): shutil.rmtree(destination)
# The 384 MB grammar model lives outside this folder: the app copies Rime/ to its
# storage but maps the model directly inside the APK.
shutil.copytree(root/'ios/build/android-resources/Rime',destination,ignore=shutil.ignore_patterns('*.gram'))
legacy=output/'grammar'
if legacy.exists(): shutil.rmtree(legacy)
grammar=Path(sys.argv[2])/'grammar'
if grammar.exists(): shutil.rmtree(grammar)
grammar.mkdir(parents=True)
for model in (root/'ios/build/android-resources/Rime').glob('*.gram'):
    try: os.link(model,grammar/model.name)
    except OSError: shutil.copyfile(model,grammar/model.name)
if not any(grammar.iterdir()): raise SystemExit('Missing grammar model')
hashes={str(p.relative_to(destination)):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(destination.rglob('*')) if p.is_file()}
(destination/'assets-manifest.json').write_text(json.dumps(hashes,sort_keys=True))

# Include the actual Android dependency licenses, alongside the shared iOS notices.
licenses=destination/'AndroidNativeLicenses'
licenses.mkdir(exist_ok=True)
deps=root/'android/build/rime-sources'
for name,paths in {
    'librime':['LICENSE'], 'boost':['LICENSE_1_0.txt'], 'yaml-cpp':['LICENSE'],
    'leveldb':['LICENSE'], 'librime-octagram':['LICENSE'], 'opencc':['LICENSE','deps/marisa-0.2.6/COPYING.md'],
}.items():
    for relative in paths:
        source=deps/name/relative
        if not source.is_file(): raise SystemExit('Missing dependency license: '+str(source))
        shutil.copyfile(source,licenses/(name+'-'+relative.replace('/','-')))
shutil.copyfile(root/'android/scripts/rime-sources.json',licenses/'source-manifest.json')
shutil.copyfile(root/'ios/Typing/Resources/Rime/Licenses/third-party-notices/vcpkg/rapidjson.txt',licenses/'rapidjson.txt')
