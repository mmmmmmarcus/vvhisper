#!/usr/bin/env python3
"""Generate/check Android parity fixtures against iOS's pinned Rime library."""
from pathlib import Path
import os,shutil,subprocess,tempfile,sys
root=Path(__file__).resolve().parents[2]
lib=root/'ios/build/dependencies/librime-static.xcframework/macos-arm64_x86_64'
fixtures=root/'android/app/src/androidTest/assets/rime-ios-candidates.tsv'
inputs=['nihao','shi','haode','wozhidaole','wozhidao','buzhidao','nizhidaoma','woyijingzhidaole','wozhidaonizaixiangshenme','wojintianyaoshangban','woxiangchifan','womenmingtianjian','wozaikaihui','nh','zhongguo','sheji','nv','lve','xian','xi\'an','can','name','zhdiao','nihoa',
 # Whole sentences exercise the grammar model.
 'chengdukejiguan','woyounengshuohuale','dangnongduguogaoshi','womenkeyishiyixia','mingtianxiawusandiankaihui','zhegegongnengyijingzuohaole','tashuodehuawotingbudong','woxiangbazhegewenjianfageini']
with tempfile.TemporaryDirectory(prefix='vvhisper-rime-parity-') as directory:
 binary=Path(directory)/'reference'
 subprocess.run(['xcrun','clang++','-arch','arm64','-std=c++17','-I'+str(lib/'Headers'),str(root/'android/scripts/rime-reference.cpp'),str(lib/'librime.a'),'-framework','CoreFoundation','-o',str(binary)],check=True)
 # Mirror the Android package: the same compiled data and grammar model, with the
 # mixed-word table in the user directory.
 shared=Path(directory)/'shared'; user=Path(directory)/'user'
 shutil.copytree(root/'ios/build/resources/Rime',shared,copy_function=os.link if os.stat(directory).st_dev==os.stat(root).st_dev else shutil.copy2)
 shutil.copytree(shared/'en_dicts',user/'en_dicts')
 output=subprocess.check_output([str(binary),str(shared),str(user)],input=('\n'.join(inputs)+'\n').encode(),stderr=subprocess.DEVNULL)
 if '--write' in sys.argv: fixtures.write_bytes(output)
 elif fixtures.read_bytes()!=output: raise SystemExit('iOS Rime candidate fixtures changed')
 print(f'iOS Rime reference: {len(inputs)} spellings verified')
