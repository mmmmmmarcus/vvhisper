#!/usr/bin/env python3
"""Compile with the iOS toolchain, then package the exact same Rime data."""
from pathlib import Path
import subprocess, sys, shutil, hashlib, json
root=Path(__file__).resolve().parents[2]
for script in ('prepare-rime.py','prepare-grammar.py','compile-rime.py'):
    subprocess.run([sys.executable,str(root/'ios/scripts'/script)],check=True)
output=Path(sys.argv[1]); output.mkdir(parents=True,exist_ok=True)
destination=output/'Rime'
if destination.exists(): shutil.rmtree(destination)
# Android's librime is built without the octagram plugin, so the 384 MB grammar
# model would be dead weight in the APK. The schema's grammar section is ignored.
shutil.copytree(root/'ios/build/resources/Rime',destination,ignore=shutil.ignore_patterns('*.gram'))
hashes={str(p.relative_to(destination)):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(destination.rglob('*')) if p.is_file()}
(destination/'assets-manifest.json').write_text(json.dumps(hashes,sort_keys=True))

# Include the actual Android dependency licenses, alongside the shared iOS notices.
licenses=destination/'AndroidNativeLicenses'
licenses.mkdir(exist_ok=True)
deps=root/'android/build/rime-sources'
for name,paths in {
    'librime':['LICENSE'], 'boost':['LICENSE_1_0.txt'], 'yaml-cpp':['LICENSE'],
    'leveldb':['LICENSE'], 'opencc':['LICENSE','deps/marisa-0.2.6/COPYING.md'],
}.items():
    for relative in paths:
        source=deps/name/relative
        if not source.is_file(): raise SystemExit('Missing dependency license: '+str(source))
        shutil.copyfile(source,licenses/(name+'-'+relative.replace('/','-')))
shutil.copyfile(root/'android/scripts/rime-sources.json',licenses/'source-manifest.json')
shutil.copyfile(root/'ios/Typing/Resources/Rime/Licenses/third-party-notices/vcpkg/rapidjson.txt',licenses/'rapidjson.txt')
