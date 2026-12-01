#!/usr/bin/env python3
"""Fail if a release tree/APK contains profile files or the user's provider keys."""
import argparse,json,zipfile
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('artifact',type=Path)
p.add_argument('--profile',type=Path,required=True)
a=p.parse_args()
keys=[v.encode() for v in json.loads(a.profile.read_text()).get('credentials',{}).values() if v]
def check(name,data):
    if name.endswith(('credentials.json','user-profile.json','profile.json')) or any(k in data for k in keys):
        raise SystemExit('Release credential scan FAILED; artifact must not be distributed.')
if a.artifact.is_dir():
    for f in a.artifact.rglob('*'):
        if f.is_file(): check(f.name,f.read_bytes())
else:
    with zipfile.ZipFile(a.artifact) as z:
        for name in z.namelist():
            if not name.endswith('/'): check(name,z.read(name))
print('Release credential scan passed; no profile or known provider keys found.')
