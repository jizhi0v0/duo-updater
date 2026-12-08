#!/usr/bin/env python3
"""Tests for .agents/skills/coverage-discovery/scripts/check-bundle.sh."""

import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = os.path.join(REPO, ".agents/skills/coverage-discovery/scripts/check-bundle.sh")


def make_app(root, name, bundle_id, short_version, build_version, feed_url=None):
    app = os.path.join(root, f"{name}.app")
    macos = os.path.join(app, "Contents", "MacOS")
    os.makedirs(macos, exist_ok=True)
    exe = os.path.join(macos, name)
    # Copy a tiny real system binary (without SIP flags) so lipo/codesign work on macOS.
    shutil.copyfile("/usr/bin/true", exe)
    os.chmod(exe, 0o755)
    plist = {
        "CFBundleIdentifier": bundle_id,
        "CFBundleName": name,
        "CFBundleExecutable": name,
        "CFBundleShortVersionString": short_version,
        "CFBundleVersion": build_version,
        "LSMinimumSystemVersion": "15.0",
    }
    if feed_url is not None:
        plist["SUFeedURL"] = feed_url
    with open(os.path.join(app, "Contents", "Info.plist"), "wb") as handle:
        plistlib.dump(plist, handle)
    subprocess.run(["codesign", "--force", "--sign", "-", app], check=True,
                   capture_output=True)
    return app


def zip_app(app_path, zip_path):
    subprocess.run(["ditto", "-c", "-k", "--keepParent", app_path, zip_path],
                   check=True, capture_output=True)


@unittest.skipUnless(sys.platform == "darwin", "check-bundle.sh inspects macOS bundles")
class CheckBundleTests(unittest.TestCase):
    def test_zip_inspection_and_diff_flags_static_build_and_changes(self):
        with tempfile.TemporaryDirectory() as tmp:
            old_dir = os.path.join(tmp, "old")
            new_dir = os.path.join(tmp, "new")
            old_app = make_app(old_dir, "Demo", "com.example.demo", "1.0.0", "9090",
                               feed_url="http://example.com/appcast.xml")
            new_app = make_app(new_dir, "Demo", "com.example.demo", "1.1.0", "9090",
                               feed_url="https://example.com/appcast.xml")
            old_zip = os.path.join(tmp, "Demo-1.0.0.zip")
            new_zip = os.path.join(tmp, "Demo-1.1.0.zip")
            zip_app(old_app, old_zip)
            zip_app(new_app, new_zip)

            res = subprocess.run([SCRIPT, "--diff", old_zip, new_zip],
                                 capture_output=True, text=True, check=True)
            out = res.stdout
            self.assertIn("  CFBundleIdentifier=com.example.demo", out)
            self.assertIn("  size-bytes=", out)
            self.assertIn("  CFBundleVersion: 9090 -> 9090 [WARN build-version-unchanged]", out)
            self.assertIn("[WARN sparkle-feed-changed]", out)

    def test_large_archive_warning_respects_threshold(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = make_app(os.path.join(tmp, "a"), "Demo", "com.example.demo", "1.0.0", "1")
            z = os.path.join(tmp, "Demo.zip")
            zip_app(app, z)
            env = dict(os.environ, CHECK_BUNDLE_LARGE_MB="0")
            res = subprocess.run([SCRIPT, z], capture_output=True, text=True,
                                 check=True, env=env)
            self.assertIn("warning large-archive >=0MB", res.stdout)

    @unittest.skipUnless(shutil.which("pkgbuild"), "pkgbuild required for .pkg fixture")
    def test_pkg_inspection_flags_risky_script_and_external_component(self):
        with tempfile.TemporaryDirectory() as tmp:
            payload = os.path.join(tmp, "root")
            make_app(os.path.join(payload, "Applications"), "Demo", "com.example.demo", "2.0.0", "20")
            ld_dir = os.path.join(payload, "Library", "LaunchDaemons")
            os.makedirs(ld_dir, exist_ok=True)
            with open(os.path.join(ld_dir, "com.example.helper.plist"), "w", encoding="utf-8") as f:
                f.write("<plist/>")

            scripts_dir = os.path.join(tmp, "scripts")
            os.makedirs(scripts_dir, exist_ok=True)
            post = os.path.join(scripts_dir, "postinstall")
            with open(post, "w", encoding="utf-8") as f:
                f.write("#!/bin/sh\nsqlite3 ~/Library/Application\\ Support/com.apple.TCC/TCC.db 'SELECT 1'\n")
            os.chmod(post, 0o755)
            pre = os.path.join(scripts_dir, "preinstall")
            with open(pre, "w", encoding="utf-8") as f:
                f.write("#!/bin/sh\nexit 0\n")
            os.chmod(pre, 0o755)

            pkg = os.path.join(tmp, "Demo.pkg")
            subprocess.run([
                "pkgbuild", "--root", payload, "--scripts", scripts_dir,
                "--identifier", "com.example.demo.pkg", "--version", "2.0.0", pkg,
            ], check=True, capture_output=True)

            res = subprocess.run([SCRIPT, pkg], capture_output=True, text=True, check=True)
            out = res.stdout
            self.assertIn("  pkg-signature ", out)
            self.assertIn("  pkg-spctl rejected", out)
            self.assertIn("  pkg-script Scripts/postinstall risk=TCC.db", out)
            self.assertIn("  pkg-script Scripts/preinstall ok", out)
            self.assertIn("  pkg-component Payload/Library/LaunchDaemons/com.example.helper.plist", out)
            self.assertIn("  CFBundleIdentifier=com.example.demo", out)


if __name__ == "__main__":
    unittest.main()
