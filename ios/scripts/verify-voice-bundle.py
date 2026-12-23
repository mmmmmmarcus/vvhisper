"""Fail release checks without emitting provider values or user content."""
from pathlib import Path
import json
import plistlib
import sys
from urllib.parse import urlsplit

app = Path(sys.argv[1])
origin = sys.argv[2].rstrip('/')
url = urlsplit(origin)
if url.scheme != 'https' or not url.hostname or url.hostname.endswith('.invalid') or url.path or url.username or url.password or url.query or url.fragment:
    raise SystemExit('Expected a production HTTPS origin')
for bundle in (app, app / 'PlugIns/vvhisperKeyboard.appex'):
    info = plistlib.loads((bundle / 'Info.plist').read_bytes())
    if info.get('VVServiceURL', '').rstrip('/') != origin:
        raise SystemExit('Incorrect voice service origin in bundle')
source = Path(__file__).resolve().parents[2] / 'shared/Resources/PrivateCredentials/credentials.json'
values = []
if source.exists():
    values = [value.encode() for value in json.loads(source.read_bytes()).values() if value]
for file in app.rglob('*'):
    if file.is_file():
        if file.name.lower() in {'credentials.json', 'profile.json'} or 'PrivateCredentials' in file.parts:
            raise SystemExit('Private resource found in release')
        content = file.read_bytes()
        if any(key in content for key in values):
            raise SystemExit('Provider credential found in release')
print('Verified voice origin and private resource exclusions')
