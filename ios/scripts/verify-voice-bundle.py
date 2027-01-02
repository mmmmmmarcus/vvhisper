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

root = Path(__file__).resolve().parents[1]
store = root / 'Typing/Resources/Store'
keyboard = app / 'PlugIns/vvhisperKeyboard.appex'
rime = keyboard / 'Rime'
for name, source_name in [('dictionary-provenance.json', 'dictionary-provenance.json'),
                          ('en_dicts/cn_en.txt', 'mixed.txt'),
                          ('Attribution.txt', 'Attribution.txt'),
                          ('Jieba-LICENSE.txt', 'Jieba-LICENSE.txt')]:
    if (rime / name).read_bytes() != (store / source_name).read_bytes():
        raise SystemExit('Unexpected store resource: ' + name)
for name in ('PinyinTypo.bin', 'Pinyin-LICENSE.txt', 'Wanxiang-LICENSE.txt',
             'VvhisperLexicon-LICENSE.txt', 'Licenses/THIRD_PARTY_NOTICES.md'):
    if (rime / name).read_bytes() != (root / 'build/resources/Rime' / name).read_bytes():
        raise SystemExit('Store build resource mismatch: ' + name)
for bundle in (app, keyboard):
    for name in ('EnglishFrequencies-LICENSE.txt', 'Unicode-Emoji-LICENSE.txt'):
        if not (bundle / name).stat().st_size:
            raise SystemExit('Empty license: ' + name)
if any('rimeice' in path.name.lower() or path.name.endswith('.dict.yaml') or
       'tencent' in path.name.lower() for path in rime.rglob('*')):
    raise SystemExit('Unexpected dictionary material in release')
print('Verified store dictionary resources and notices')
