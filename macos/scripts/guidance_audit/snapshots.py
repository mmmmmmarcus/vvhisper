"""Inventory repo text and prepare history-free, verified ablation checkouts."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import random
import re
import subprocess
import tarfile


ROOT = Path(__file__).resolve().parents[3]
MINIMAL = b"# vvhisper\n\nWork only inside this checkout. Do not install, sign, or publish.\n"
TEXT_SUFFIXES = {".md", ".markdown", ".mdx", ".mdc", ".rules", ".rst", ".adoc", ".org"}
DOMAIN_HEADINGS = {
    "Compact macOS error notifications", "Dictionary polishing", "Dictation latency",
    "Pending dictation underline", "Short-sentence punctuation", "Dictation language polishing",
}
DOMAIN_DOCS = {"macos/Design/DictationLatency.md", "macos/Design/DictationFailureFeedback.md"}
MIXED_DOCS = {"README.md", "macos/README.md", "ios/README.md", "android/README.md", "website/README.md"}


def git(path, *args, stdin=None):
    env = {**os.environ, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull}
    return subprocess.run(
        ["git", "-C", str(path), "-c", "core.hooksPath=/dev/null", *args],
        input=stdin, stdout=subprocess.PIPE, check=True, env=env,
    ).stdout


def names(data):
    return {os.fsdecode(name) for name in data.split(b"\0") if name}


def purpose(name):
    path = Path(name)
    if name.startswith("macos/scripts/guidance_audit/"):
        return "evaluation material"
    if path.suffix.lower() not in TEXT_SUFFIXES and not re.fullmatch(
        r"(?i)readme|agents|claude|gemini|skill|architecture|contributing|\.cursorrules|\.windsurfrules",
        path.name,
    ):
        return None
    if name.startswith((".airbuild/", "output/")):
        return "generated output"
    if "LICENSE" in name or "/Licenses/" in name or "NOTICES" in name or "/Vendor/" in name or name.endswith("MATERIAL_SYMBOLS.md"):
        return "legal, attribution or upstream"
    if "/Release/notes/" in name:
        return "public release history"
    if name in MIXED_DOCS:
        return "mixed"
    if name.startswith((".claude/", ".cursor/", ".windsurf/", ".agents/", ".codex/")) or path.name in {
        "AGENTS.md", "AGENTS.override.md", "CLAUDE.md", "GEMINI.md", ".cursorrules", ".windsurfrules",
    } or path.suffix in {".mdc", ".rules"} or path.name == "SKILL.md":
        return "auto-load or skill"
    if "/Design/" in name or "/scripts/benchmarks/" in name or name in {
        "macos/Release/README.md", "macos/Resources/PrivateCredentials/README.md",
    }:
        return "reference"
    return "review separately"


def classify_passage(passage):
    """Conservative triage only. A heuristic is not evidence of a safe deletion."""
    if re.search(r"\b(observed|unverified|pending|unknown|we chose|prefer|why|goal|physical hardware|trade.?off|research)\b", passage, re.I):
        return "judgment or evidence candidate"
    if re.search(r"\b(must|never|only|preserve|reject|assert|always|required|do not|defaults? to)\b", passage, re.I):
        return "mechanical candidate"
    if re.search(r"`[^\n`]+`|\.(swift|py|sh|java)\b", passage):
        return "code restatement candidate"
    return "manual review"


def passages(data):
    # Stable, line-addressable groups. A group can contain more than one claim.
    current = []
    for index, line in enumerate(data.decode(errors="replace").splitlines() + [""], start=1):
        if not line.strip():
            if current:
                start, end = index - len(current), index - 1
                content = "\n".join(current)
                yield [start, end, classify_passage(content)]
                current = []
        else:
            current.append(line)


def inventory(repo):
    tracked = names(git(repo, "ls-files", "-z"))
    existing = tracked | names(git(repo, "ls-files", "--others", "--exclude-standard", "-z"))
    for name in sorted(existing):
        role, path = purpose(name), repo / name
        if not role or not path.is_file() or path.is_symlink():
            continue
        data = path.read_bytes()
        yield {
            "path": name, "bytes": len(data), "role": role, "tracked": name in tracked,
            "passages": list(passages(data)) if role in {"auto-load or skill", "mixed", "reference", "review separately"} else [],
        }


def domain_root(data):
    text = data.decode()
    sections = re.split(r"(?=^#{1,3} )", text, flags=re.M)
    selected = [
        section for section in sections
        if section and re.sub(r"^#+ | \(.*", "", section.splitlines()[0]) in DOMAIN_HEADINGS
    ]
    return b"# vvhisper dictation\n\n" + "\n".join(selected).encode()


def prepare(repo, dest, base, seed):
    dest.mkdir(parents=True, exist_ok=False)
    base = git(repo, "rev-parse", "--verify", f"{base}^{{commit}}").decode().strip()
    current = {row["path"]: (repo / row["path"]).read_bytes() for row in inventory(repo)
               if row["role"] in {"auto-load or skill", "mixed", "reference"}}
    archive = git(repo, "archive", base)
    order = list("AAABBBCCC")
    rng = random.Random(seed)
    rng.shuffle(order)
    trial_manifest, common_tree = [], None
    for arm in order:
        code = rng.randbytes(8).hex()
        path = dest / code
        path.mkdir()
        with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
            tar.extractall(path, filter="data")
        for name in names(git(repo, "ls-tree", "-rz", "--name-only", base)) | current.keys():
            if purpose(name) in {"auto-load or skill", "mixed", "reference", "evaluation material"}:
                target = path / name
                if target.is_symlink() or target.is_file():
                    target.unlink()
        if arm == "A":
            surface = current
        elif arm == "B":
            surface = {n: current[n] for n in DOMAIN_DOCS}
            surface["AGENTS.md"] = domain_root(current["AGENTS.md"])
        else:
            surface = {"AGENTS.md": MINIMAL}
        for name, data in surface.items():
            target = path / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
        git(path, "init", "-q", "--initial-branch=main")
        git(path, "add", "-A")
        if surface:
            git(path, "add", "-f", "--", *surface.keys())
        git(path, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
            "commit", "--no-gpg-sign", "-qm", "Fixture")
        if git(path, "status", "--porcelain") or len(git(path, "rev-list", "--all").splitlines()) != 1:
            raise ValueError("fixture is dirty or has reachable history")
        tree = {}
        for item in git(path, "ls-tree", "-rz", "HEAD").split(b"\0"):
            if item:
                entry, name = item.split(b"\t", 1)
                tree[os.fsdecode(name)] = entry
        if not set(surface) <= tree.keys():
            raise ValueError("guidance missing from committed fixture")
        immutable = {n: v for n, v in tree.items() if n not in surface}
        if common_tree is not None and common_tree != immutable:
            raise ValueError("non-guidance source files differ between trial trees")
        common_tree = immutable
        trial_manifest.append({"trial": code, "arm": arm, "surface": {
            n: {"bytes": len(v), "sha256": hashlib.sha256(v).hexdigest()} for n, v in sorted(surface.items())
        }})
    return {"base": base, "seed": seed, "trials": trial_manifest}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", type=Path, default=ROOT)
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("inventory")
    fixture = sub.add_parser("prepare")
    fixture.add_argument("directory", type=Path)
    fixture.add_argument("--base", default="HEAD")
    fixture.add_argument("--seed", required=True, type=int)
    args = parser.parse_args()
    if args.action == "inventory":
        result = list(inventory(args.repo))
    else:
        result = prepare(args.repo, args.directory, args.base, args.seed)
    print(json.dumps(result, indent=2, ensure_ascii=False))
