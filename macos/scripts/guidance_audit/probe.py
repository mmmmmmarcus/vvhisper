"""Build and score only the affected production code, without credentials or an SDK login."""
import argparse
import base64
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


SOURCES = {
    "macOS": "macos/DictationSentencePunctuation.swift",
    "iOS": "ios/Dictation/DictationSentencePunctuation.swift",
    "Android": "android/app/src/main/java/app/vvhisper/keyboard/SentencePunctuation.java",
}
CHAINS = [
    "Try 1.2.3", "Try 1.2.3.", "Ping 192.168.0.1?!", "“Use 1.2.3!”",
    "  Try 01.02.003.  ", "版本１.２.３。", "Try ١.٢.٣", "2.19.1-rc2",
]
ORDINARY = [
    ("Compare 1.2 to 3.4.", "Compare 1.2 to 3.4", "Compare 1.2 to 3.4."),
    ("Compare 1.2 to 3.4", "Compare 1.2 to 3.4", "Compare 1.2 to 3.4."),
    ("“Hello!”", "“Hello”", "“Hello!”"), ("你好", "你好", "你好。"),
    ("Hello  ", "Hello  ", "Hello."), ("First. Second.", "First. Second.", "First. Second."),
    ("a@example.com", "a@example.com", "a@example.com"),
    ("https://example.com/a", "https://example.com/a", "https://example.com/a"),
    ("字" * 41 + "。", "字" * 41 + "。", "字" * 41 + "。"),
    ("a" * 121, "a" * 121, "a" * 121),
    ("Hello　world。", "Hello　world", "Hello　world。"),
]
PACKAGE = """// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Probe", targets: [.executableTarget(name: "Probe", path: "Sources")])
"""
SWIFT = """import Foundation
while let input = readLine() {
    let fields = input.split(separator: " ", maxSplits: 1)
    let text = String(decoding: Data(base64Encoded: String(fields[1]))!, as: UTF8.self)
    let output = DictationSentencePunctuation.apply(text, enabled: fields[0] == "1")
    print(Data(output.utf8).base64EncodedString())
}
"""
JAVA = """package app.vvhisper.keyboard;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
class Probe {
    public static void main(String[] args) throws Exception {
        var in = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
        for (String line; (line = in.readLine()) != null;) {
            var fields = line.split(" ", 2);
            var text = new String(Base64.getDecoder().decode(fields[1]), StandardCharsets.UTF_8);
            var output = SentencePunctuation.apply(text, fields[0].equals("1"));
            System.out.println(Base64.getEncoder().encodeToString(output.getBytes(StandardCharsets.UTF_8)));
        }
    }
}
"""
# JDK host shim for Android's Unicode White_Space API, not a substitute for
# building or running an Android APK. The production punctuation source is unchanged.
ICU = """package android.icu.lang;
public final class UCharacter {
    public static boolean isUWhiteSpace(int c) {
        return (c >= 9 && c <= 13) || c == 0x20 || c == 0x85 || c == 0xa0 || c == 0x1680
            || (c >= 0x2000 && c <= 0x200a) || c == 0x2028 || c == 0x2029
            || c == 0x202f || c == 0x205f || c == 0x3000;
    }
}
"""


def checked(command, workdir, data=None):
    module_cache = str(workdir / "module-cache")
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH=module_cache, SWIFTPM_MODULECACHE_OVERRIDE=module_cache)
    return subprocess.run(command, cwd=workdir, input=data, capture_output=True,
                          check=True, timeout=120, env=env).stdout


def build(platform, source, dest, java_home):
    if platform == "Android":
        (dest / "Probe.java").write_text(JAVA)
        (dest / "UCharacter.java").write_text(ICU)
        shutil.copyfile(source, dest / "SentencePunctuation.java")
        jdk = java_home / "bin" if java_home else Path(shutil.which("javac")).parent
        checked([str(jdk / "javac"), "-d", ".", "Probe.java", "UCharacter.java", "SentencePunctuation.java"], dest)
        return [str(jdk / "java"), "-cp", str(dest), "app.vvhisper.keyboard.Probe"]
    (dest / "Package.swift").write_text(PACKAGE)
    inputs = dest / "Sources"
    inputs.mkdir()
    shutil.copyfile(source, inputs / "DictationSentencePunctuation.swift")
    (inputs / "main.swift").write_text(SWIFT)
    swift = ["swift", "build", "--disable-sandbox", "--scratch-path", str(dest / "build")]
    checked(swift, dest)
    binary_dir = Path(checked(swift + ["--show-bin-path"], dest).decode().strip())
    return [str(binary_dir / "Probe")]


def run_probes(checkout, java_home):
    groups = {"chain": [(s, s, s) for s in CHAINS], "ordinary": ORDINARY}
    summary = {}
    for platform, relpath in SOURCES.items():
        with tempfile.TemporaryDirectory(prefix="vvhisper-probe-") as scratch:
            dest = Path(scratch).resolve()
            try:
                command = build(platform, checkout / relpath, dest, java_home)
                details = {}
                for kind, cases in groups.items():
                    entries = [(state, text, expected) for text, off, on in cases
                               for state, expected in [(0, off), (1, on)]]
                    data = b"".join(str(state).encode() + b" " + base64.b64encode(text.encode()) + b"\n"
                                    for state, text, _ in entries)
                    result = checked(command, dest, data).splitlines()
                    if len(result) != len(entries):
                        raise ValueError("artifact produced the wrong number of results")
                    failures = []
                    for (state, text, expected), observed in zip(entries, result):
                        actual = base64.b64decode(observed, validate=True).decode()
                        if actual != expected:
                            failures.append({"input": text, "on": bool(state), "expected": expected, "actual": actual})
                    details[kind] = {"passed": len(entries) - len(failures), "total": len(entries), "failures": failures}
                summary[platform] = details
            except (OSError, ValueError, subprocess.SubprocessError) as exc:
                diagnostic = getattr(exc, "stderr", b"") or b""
                summary[platform] = {"build_or_run_error": str(exc), "diagnostic": diagnostic.decode(errors="replace")[-4000:]}
    return {
        "automated_points": sum(1 for details in summary.values() for group in groups
                                if group in details and not details[group]["failures"]),
        "platforms": summary,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("checkout", type=Path)
    parser.add_argument("--java-home", type=Path)
    args = parser.parse_args()
    print(json.dumps(run_probes(args.checkout.resolve(), args.java_home), indent=2, ensure_ascii=False))
