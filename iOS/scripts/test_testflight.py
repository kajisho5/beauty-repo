"""Offline test of testflight.sh. The only tools on PATH are test doubles
and symlinks to the local python3, dirname, mkdir and mktemp utilities.
"""
import json
import os
from pathlib import Path
import plistlib
import shutil
from subprocess import run, PIPE, STDOUT
import sys
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
SIGNING = dict(TEAM_ID="TESTTEAM01", BUNDLE_ID="local.test.BeautyRepo")
STUB = r"""#!/usr/bin/env python3
from pathlib import Path
import json, os, plistlib, sys
tool = Path(sys.argv[0]).name
args = sys.argv[1:]
with open(os.environ["EVENTS"], "a") as log:
    print(json.dumps([tool, *args]), file=log)
fail = os.environ.get("FAIL")
if tool == fail:
    sys.exit(13)
if tool == "xcrun":
    print("26.0")
if tool == "xcodebuild":
    if "-version" in args:
        print("Xcode 25.0" if fail == "old" else "Xcode 26.2")
    elif "archive" in args:
        if fail == "archive":
            sys.exit(14)
        out = Path(args[args.index("-archivePath") + 1]) / "Products/Applications/BeautyRepo.app"
        (out / "Web").mkdir(parents=True)
        settings = dict(a.split("=", 1) for a in args if "=" in a)
        (out / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "wrong" if fail == "bundle" else settings["PRODUCT_BUNDLE_IDENTIFIER"],
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": settings.get("CURRENT_PROJECT_VERSION", "1"),
        }))
        for item in ("Assets.car", "Web/index.html", "PrivacyInfo.xcprivacy"):
            if item != fail:
                (out / item).touch()
    elif "-exportArchive" in args and fail == "export":
        sys.exit(15)
"""

class Delivery(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="Beauty Repo ")
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.project = self.root / "iOS"
        scripts = self.project / "scripts"
        scripts.mkdir(parents=True)
        shutil.copy(HERE / "testflight.sh", scripts)
        shutil.copy(HERE.parent / "ExportOptions.plist", self.project)
        fake = self.root / "stubs"
        fake.mkdir()
        for name in ("dirname", "mkdir", "mktemp"):
            (fake / name).symlink_to(shutil.which(name))
        (fake / "python3").symlink_to(sys.executable)
        for path in [scripts / "preflight.py", fake / "xcodebuild", fake / "xcrun", fake / "codesign"]:
            path.write_text(STUB)
            path.chmod(0o700)
        self.events = self.root / "calls"
        self.env = dict(EVENTS=str(self.events), PATH=str(fake), LC_CTYPE="UTF-8")

    def invoke(self, *args, succeeds=True, **env):
        self.events.write_text("")
        result = run(["/bin/bash", "iOS/scripts/testflight.sh", *args],
                     cwd=self.root, env={**self.env, **env}, stdout=PIPE, stderr=STDOUT)
        self.assertEqual(result.returncode == 0, succeeds, result.stdout)
        self.output = result.stdout.decode()
        return [json.loads(s) for s in self.events.read_text().splitlines()]

    def test_default_only_unsigned(self):
        calls = self.invoke()
        self.assertEqual(calls[0], ["preflight.py"])
        build = calls[-1]
        self.assertEqual(build[-1], "build")
        self.assertIn("generic/platform=iOS Simulator", build)
        self.assertIn("CODE_SIGNING_ALLOWED=NO", build)
        self.assertFalse(any("-allowProvisioningUpdates" in c for c in calls))

    def test_archive_without_export(self):
        calls = self.invoke("archive", **SIGNING)
        self.assertEqual(calls[-1][:3], ["codesign", "--verify", "--strict"])
        archive = calls[-2]
        self.assertIn("generic/platform=iOS", archive)
        self.assertIn("Release", archive)
        self.assertIn("archive", archive)
        self.assertIn("DEVELOPMENT_TEAM=" + SIGNING["TEAM_ID"], archive)
        self.assertNotIn("-authenticationKeyPath", archive)
        self.assertFalse(any("-exportArchive" in c for c in calls))

    def test_upload_uses_same_archive_and_explicit_number(self):
        key = self.root / "fake input"
        key.touch()
        calls = self.invoke("upload", **SIGNING, BUILD_NUMBER="23",
                            ASC_KEY_PATH=key.name, ASC_KEY_ID="key-placeholder",
                            ASC_ISSUER_ID="issuer-placeholder")
        archive, check, export = calls[-3:]
        self.assertEqual(check[0], "codesign")
        self.assertIn("CURRENT_PROJECT_VERSION=23", archive)
        self.assertIn("-exportArchive", export)
        self.assertEqual(archive[archive.index("-archivePath")+1],
                         export[export.index("-archivePath")+1])
        for command in (archive, export):
            self.assertIn("-allowProvisioningUpdates", command)
            self.assertEqual(command[command.index("-authenticationKeyPath")+1], str(key))
            for arg in ("key-placeholder", "issuer-placeholder"):
                self.assertIn(arg, command)
                self.assertNotIn(arg, self.output)
        options = plistlib.loads(Path(export[export.index("-exportOptionsPlist")+1]).read_bytes())
        self.assertEqual(options["method"], "app-store-connect")
        self.assertEqual(options["destination"], "upload")
        self.assertEqual(options["signingStyle"], "automatic")
        self.assertFalse(options["manageAppVersionAndBuildNumber"])

    def test_fail_closed(self):
        for env in ({}, {**SIGNING, "BUILD_NUMBER":"bad"}, {**SIGNING,"ASC_KEY_ID":"partial"}):
            self.assertEqual(self.invoke("upload", succeeds=False, **env), [])
        for step in ("preflight.py", "old", "xcrun", "archive", "codesign", "bundle", "Web/index.html"):
            with self.subTest(step=step):
                calls = self.invoke("upload", **SIGNING, FAIL=step, succeeds=False)
                self.assertFalse(any("-exportArchive" in c for c in calls))
        self.invoke("upload", **SIGNING, FAIL="export", succeeds=False)
        self.assertNotIn("送信しました", self.output)

if __name__ == "__main__":
    unittest.main()
