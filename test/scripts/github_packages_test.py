"""Check incremental publication against an in-memory GitHub release."""

import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "packages", Path(__file__).resolve().parents[2] / "scripts/github_packages.py"
)
PACK = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PACK)
SOURCE = "a" * 40
TAG = "v1.16.11"
LABEL = "1.16.11-20261220"


class GithubPackagesTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.release = None
        self.calls = []
        self.env = patch.dict(
            os.environ,
            GITHUB_REPOSITORY=PACK.REPO,
            RELEASE_ID="7",
            RELEASE_NAME="Mithka",
            ARTIFACT_LABEL=LABEL,
            MACOS_ONLY="false",
            PRERELEASE="false",
        )
        self.env.start()
        self.addCleanup(self.env.stop)
        for mock in (
            patch.object(PACK, "api", side_effect=self.api),
            patch.object(PACK, "verify_tag"),
            patch.object(subprocess, "run", side_effect=self.upload),
        ):
            mock.start()
            self.addCleanup(mock.stop)

    def api(self, path, payload=None, missing_ok=False):
        self.calls.append((path, payload))
        if path == "":
            self.assertIsNone(self.release)
            self.release = dict(id=7, assets=[], **payload)
        elif payload:
            self.assertEqual(path, "7")
            self.release.update(payload)
        return self.release

    def upload(self, argv):
        self.assertEqual(
            argv[:4], ["gh", "release", "upload", self.release["tag_name"]]
        )
        self.assertNotIn("--clobber", argv)
        path = Path(argv[4])
        size, digest = PACK.metadata(path)
        self.release["assets"].append(dict(name=path.name, size=size, digest=digest))
        return subprocess.CompletedProcess(argv, 0)

    def read(self):
        return PACK.check(PACK.api("7"), self.release["tag_name"], SOURCE, "7")

    def group(self, name):
        for suffix in PACK.GROUPS[name]:
            (self.root / f"mithka-{LABEL}-{suffix}").write_bytes(b"binary")
        PACK.publish_group(self.release["tag_name"], LABEL, name, self.root, self.read)

    def test_open_both_public_channels_without_moving_latest(self):
        tag = TAG
        for nightly in (False, True):
            os.environ["PRERELEASE"] = str(nightly).lower()
            self.release = None
            self.assertEqual(PACK.open_release(tag, SOURCE), 7)
            self.assertEqual(PACK.open_release(tag, SOURCE), 7)
            self.assertFalse(self.release["draft"])
            self.assertEqual(self.release["prerelease"], nightly)
            self.assertEqual(self.release["tag_name"], TAG)
            self.assertEqual(self.release["target_commitish"], "nightly" if nightly else "master")
            self.assertEqual(self.release["make_latest"], "false")
            self.assertEqual(self.release["assets"], [])
            for key, value in (
                ("draft", True),
                ("id", 8),
                ("prerelease", not nightly),
                ("body", "existing release"),
                ("tag_name", "different"),
            ):
                with self.assertRaises(ValueError):
                    PACK.check({**self.release, key: value}, tag, SOURCE, "7")

    def test_files_appear_by_platform_without_clobbering_earlier_assets(self):
        PACK.open_release(TAG, SOURCE)
        self.group("linux-arm64")
        self.assertEqual(len(self.release["assets"]), 3)
        self.group("android-arm64-v8a")
        self.group("linux-arm64")
        self.assertEqual(len(self.release["assets"]), 4)
        self.release["assets"][0]["digest"] = "wrong"
        with self.assertRaisesRegex(ValueError, "different asset"):
            self.group("linux-arm64")
        with self.assertRaisesRegex(ValueError, "incomplete"):
            PACK.publish_group(TAG, LABEL, "windows-x64", self.root, self.read)
        self.assertEqual(len(self.release["assets"]), 4)

    def test_signed_macos_metadata_must_ship_as_a_pair_with_the_zips(self):
        PACK.open_release(TAG, SOURCE)
        (self.root / f"mithka-{LABEL}-macos-arm64.xml").write_bytes(b"arm")
        with self.assertRaisesRegex(ValueError, "incomplete"):
            self.group("macos-universal")
        self.assertFalse(self.release["assets"])
        (self.root / f"mithka-{LABEL}-macos-x64.xml").write_bytes(b"intel")
        self.group("macos-universal")
        self.assertEqual(len(self.release["assets"]), 4)
        with patch.dict(os.environ, MACOS_ONLY="true"):
            PACK.finish(TAG, SOURCE, "7", LABEL, self.root, "notes", self.read)

    def test_plain_tag_cannot_change_channel_or_accept_invalid_configuration(self):
        PACK.open_release(TAG, SOURCE)
        for flag in ("true", "", "maybe"):
            with patch.dict(os.environ, PRERELEASE=flag), self.assertRaises(ValueError):
                PACK.open_release(TAG, SOURCE)
        self.assertIsNone(PACK.TAG.fullmatch(TAG + "-nightly.20261220.aaaaaaa"))

    def test_upload_requires_the_matching_version_and_nightly_commit(self):
        nightly = "1.16.11-nightly-20261220-aaaaaaa"
        with patch.object(PACK, "publish_group") as publish:
            for channel, label in [
                ("false", nightly), ("true", LABEL),
                ("true", nightly.replace("aaaaaaa", "bbbbbbb")),
                ("true", nightly.replace("1.16.11", "1.16.12")),
                ("false", LABEL.replace("1.16.11", "1.16.12")),
            ]:
                with patch.dict(os.environ, PRERELEASE=channel, ARTIFACT_LABEL=label):
                    with self.assertRaises(ValueError):
                        PACK.main("upload", TAG, SOURCE, "linux-arm64")
            publish.assert_not_called()
            with patch.dict(os.environ, PRERELEASE="true", ARTIFACT_LABEL=nightly):
                PACK.main("upload", TAG, SOURCE, "linux-arm64")
            publish.assert_called_once()

    def test_finalization_uses_original_id_and_only_promotes_verified_stable(self):
        tag = TAG
        for nightly in (False, True):
            os.environ["PRERELEASE"] = str(nightly).lower()
            self.release = None
            PACK.open_release(tag, SOURCE)
            self.calls.clear()
            for group in PACK.GROUPS:
                self.group(group)
            if not nightly:
                (self.root / "release-manifest.json").write_text("{}")

            def finish():
                PACK.finish(
                    tag, SOURCE, "7", LABEL, self.root, "release notes", self.read
                )

            missing = self.release["assets"].pop()
            with self.assertRaisesRegex(ValueError, "missing uploaded"):
                finish()
            self.assertFalse(any(payload for _, payload in self.calls))
            self.release["assets"].append(missing)
            self.release["body"] += "\nOwner's edit"
            finish()
            self.assertTrue(all(path == "7" for path, _ in self.calls))
            self.assertEqual(self.release["body"], "release notes\nOwner's edit")
            self.assertEqual(
                self.release["make_latest"], "false" if nightly else "true"
            )
            if not nightly:
                self.assertEqual(
                    self.release["assets"][-1]["name"], "release-manifest.json"
                )
                (self.root / "release-manifest.json").unlink()
