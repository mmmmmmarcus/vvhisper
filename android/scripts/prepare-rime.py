#!/usr/bin/env python3
"""Fetch checksum-pinned source dependencies; no downloads at runtime."""
import hashlib, json, pathlib, tarfile, urllib.request
root = pathlib.Path(__file__).resolve().parents[1]
manifest = json.loads((root/'scripts/rime-sources.json').read_text())
for name, entry in manifest.items():
    destination = root/'build/rime-sources'/name
    stamp = destination/'.vvhisper-sha256'
    if stamp.exists() and stamp.read_text() == entry['sha256']: continue
    archive = destination.parent/(name+'.archive')
    archive.parent.mkdir(parents=True, exist_ok=True)
    if not archive.exists() or hashlib.sha256(archive.read_bytes()).hexdigest() != entry['sha256']:
        urllib.request.urlretrieve(entry['url'], archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != entry['sha256']:
        raise SystemExit('Checksum mismatch: '+name)
    destination.mkdir(parents=True, exist_ok=True)
    with tarfile.open(archive) as source:
        prefix = source.getmembers()[0].name.split('/')[0]+'/'
        for member in source.getmembers():
            if not member.name.startswith(prefix): continue
            member.name = member.name[len(prefix):]
            if member.name: source.extract(member, destination, filter='data')
    stamp.write_text(entry['sha256'])
