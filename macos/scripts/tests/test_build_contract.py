"""Cross-check packaging declarations that live in different tool formats."""
from pathlib import Path
import os
import plistlib
import re
import subprocess
import unittest


REPO = Path(__file__).resolve().parents[3]
MAC = REPO / "macos"
GENERATED_CREDENTIALS = "macos/Resources/PrivateCredentials/credentials.json"


def unique_match(pattern, source):
    matches = re.findall(pattern, source, re.MULTILINE)
    if len(matches) != 1:
        raise ValueError(f"expected one declaration matching {pattern}, got {len(matches)}")
    return matches[0]


def deployment_versions(manifest, build, bundle):
    return {
        "SwiftPM": unique_match(r'platforms:\s*\[\s*\.macOS\("([\d.]+)"\)', manifest),
        "Swift build script": unique_match(r'^EXPECTED_DEPLOYMENT_TARGET="([\d.]+)"$', build),
        "Icon compiler": unique_match(r'^\s*--minimum-deployment-target ([\d.]+)\s', bundle),
        "Application plist": unique_match(r'<key>LSMinimumSystemVersion</key>\s*<string>([\d.]+)</string>', bundle),
    }


class BuildContractTests(unittest.TestCase):
    def test_deployment_target_agrees_across_build_and_bundle(self):
        versions = deployment_versions(
            (MAC / "Package.swift").read_text(),
            (MAC / "build.sh").read_text(),
            (MAC / "create_app_bundle.sh").read_text(),
        )
        self.assertEqual(len(set(versions.values())), 1, versions)

    def test_build_rejects_conflicting_targets_before_provisioning(self):
        for overrides, expected in [
            ({"ARCHS": "x86_64"}, "supports arm64 only"),
            ({"MACOS_DEPLOYMENT_TARGET": "1.0"}, "remove the deployment target override"),
        ]:
            with self.subTest(overrides=overrides):
                env = {k: v for k, v in os.environ.items() if k not in {"ARCHS", "MACOS_DEPLOYMENT_TARGET"}}
                env.update(overrides)
                result = subprocess.run(["bash", str(MAC / "build.sh")], capture_output=True, env=env,
                                        text=True, timeout=10)
                self.assertEqual(result.returncode, 1)
                self.assertIn(expected, result.stderr)

    def test_application_is_a_menu_bar_agent(self):
        # Check the actual Info.plist template, not helper plists with similar keys.
        source = (MAC / "create_app_bundle.sh").read_text()
        templates = re.findall(r'<plist version="1\.0">.*?</plist>', source, re.DOTALL)
        expected = [template for template in templates if "<key>LSMinimumSystemVersion</key>" in template]
        self.assertEqual(len(expected), 1)
        self.assertIs(plistlib.loads(expected[0].encode())["LSUIElement"], True)

    def test_generated_credentials_cannot_enter_the_index_unintentionally(self):
        def git(*args):
            return subprocess.run(["git", "-C", str(REPO), *args], capture_output=True, check=True)

        # --no-index tests the ignore rule even if a developer force-added the file.
        git("check-ignore", "--no-index", "--", GENERATED_CREDENTIALS)
        self.assertEqual(git("ls-files", "-z", "--", GENERATED_CREDENTIALS).stdout, b"")
