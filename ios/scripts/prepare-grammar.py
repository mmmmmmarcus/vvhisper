#!/usr/bin/env python3
"""Fetch the pinned, checksummed Wanxiang n-gram model. No runtime downloads.

The 384 MB model is a build input like the Rime library, never committed.
Upstream replaces its "LTS" release asset in place, so a fresh download can stop
matching this pin. Re-measure conversion accuracy before adopting a new SHA-256.
"""
import hashlib
from pathlib import Path
import shutil
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
NAME = "wanxiang-lts-zh-hans.gram"
URL = "https://github.com/amzxyz/RIME-LMDG/releases/download/LTS/" + NAME
SHA256 = "f524299e34277883f36068ec2cd036bac91d16656c39f66279c91408aa0a742b"
SIZE = 383997996
DEST = ROOT / "build/dependencies/grammar"
MODEL = DEST / NAME
STAMP = DEST / "grammar.sha256"


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            value.update(block)
    return value.hexdigest()


if __name__ == "__main__":
    # The stamp avoids hashing 384 MB on every build; size catches truncation.
    if STAMP.exists() and STAMP.read_text() == SHA256 and MODEL.is_file() and MODEL.stat().st_size == SIZE:
        raise SystemExit(0)
    DEST.mkdir(parents=True, exist_ok=True)
    if not (MODEL.is_file() and MODEL.stat().st_size == SIZE and digest(MODEL) == SHA256):
        partial = DEST / (NAME + ".partial")
        with urllib.request.urlopen(URL, timeout=120) as response, partial.open("wb") as output:
            shutil.copyfileobj(response, output, 1 << 20)
        if digest(partial) != SHA256:
            partial.unlink()
            raise SystemExit("Grammar model checksum mismatch: upstream replaced the LTS asset; re-pin after measuring it")
        partial.replace(MODEL)
    STAMP.write_text(SHA256)
    print("Prepared " + NAME + " (SHA-256 verified)")
