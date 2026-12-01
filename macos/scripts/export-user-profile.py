#!/usr/bin/env python3
"""Export this Mac's user configuration, never displaying credential values."""
import argparse, base64, json, os, plistlib, subprocess
from pathlib import Path

PREFIXES = ('dictation', 'button', 'siriButton', 'remote', 'soundcoreDictationInput', 'voiceInputGain.', 'voiceReleaseBuffer.', 'autoComputer', 'computerUse', 'agent', 'firstGenerationIdleTimeout')
DENIED = {'dictationDictionary', 'dictationPolish', 'dictationSentencePunctuation', 'dictationSeedAppID'}
def allowed(key):
    return key.startswith(PREFIXES) and key not in DENIED and not any(s in key.lower() for s in ('peripheral','bookmark','history','timing','verified','migration','permission'))
def wrap(value):
    if isinstance(value, bytes): return {'$data': base64.b64encode(value).decode()}
    if isinstance(value, dict): return {k: wrap(v) for k,v in value.items()}
    if isinstance(value, list): return [wrap(v) for v in value]
    return value

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('destination', type=Path)
    args=parser.parse_args()
    if args.destination.exists(): raise ValueError('Destination already exists')
    result=subprocess.run(['defaults','export','com.viberemote.app','-'],capture_output=True,check=True)
    prefs=plistlib.loads(result.stdout)
    cache=Path.home()/'Library/Application Support/vvhisper/user-profile.json'
    old=json.loads(cache.read_text()) if cache.exists() else {}
    keys=old.get('credentials',{})
    # Migration reads the previously installed personal build; no keys enter a new bundle.
    resources=Path('/Applications/vvhisper.app/Contents/Resources')
    candidates=list(resources.rglob('PrivateCredentials/credentials.json'))
    if candidates:
        legacy=json.loads(candidates[0].read_text())
        for name,role in [('seed','seedASR'),('ark','polishing'),('openai','openAI'),('openrouter','computerUse')]:
            if legacy.get(name) and role not in keys: keys[role]=legacy[name]
    for role,service in [('seedASR','com.viberemote.dictation.seedasr'),('polishing','com.viberemote.dictation.ark'),('openAI','com.viberemote.dictation.openai'),('computerUse','com.viberemote.agent.openrouter')]:
        if role in keys: continue
        result=subprocess.run(['security','find-generic-password','-s',service,'-a','api-key','-w'],capture_output=True)
        if result.returncode==0 and result.stdout.strip(): keys[role]=result.stdout.decode().strip()
    if not keys.get('seedASR') or not keys.get('polishing'): raise ValueError('Required credentials unavailable')
    words=json.loads(prefs.get('dictationDictionary', b'[]'))
    profile=old.get('profile',{})
    profile.update(dictionary=[entry['word'] for entry in words],macos={k:wrap(v) for k,v in prefs.items() if allowed(k)})
    document=dict(format='vvhisper',version=2,credentials=keys,settings=dict(polishDictation=prefs.get('dictationPolish',True),sentencePunctuation=prefs.get('dictationSentencePunctuation',True)),profile=profile)
    data=(json.dumps(document,ensure_ascii=False,indent=2,sort_keys=True)+'\n').encode()
    args.destination.parent.mkdir(parents=True,exist_ok=True)
    fd=os.open(args.destination,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600)
    with os.fdopen(fd,'wb') as f: f.write(data)
    print('Profile exported. Credentials were not displayed.')
if __name__=='__main__':
    try: main()
    except Exception: raise SystemExit('Could not export profile; destination or local configuration needs attention.')
