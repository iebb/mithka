"""Run the workflow's real snapshot/version/tag programs against fake Git."""

import os
import json
from pathlib import Path
import re
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = (ROOT / ".github/workflows/release.yml").read_text()
SOURCE = "a" * 40
CONTROLLER = "b" * 40


def program(name):
    block = re.search(
        r"      - name: "
        + re.escape(name)
        + r"\n.*?        run: \|\n(.*?)(?=\n      - |\n  [a-z]|\Z)",
        WORKFLOW,
        re.S,
    )[1]
    return textwrap.dedent(block)


class ReleaseSnapshotWorkflowTest(unittest.TestCase):

    def test_linux_snapshot_runs_old_builders_in_output_directory(self):
        step = WORKFLOW.split("      - name: Build Linux AppImage\n")[1].split(
            "        run:"
        )[0]
        self.assertIn("working-directory: dist", step)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "dist").mkdir()
            (root / "scripts").mkdir()
            builder = root / "scripts/build-linux-appimage.sh"
            builder.write_text(
                """#!/usr/bin/env bash
set -eu
test -d "$2"
touch "$3" "$(basename "$3").zsync"
test -f "$3.zsync"
"""
            )
            builder.chmod(0o700)
            for arch in ("x64", "arm64"):
                (root / f"build/linux/{arch}/release/bundle").mkdir(parents=True)
                script = (
                    program("Build Linux AppImage")
                    .replace("${{ matrix.architecture }}", arch)
                    .replace("${{ needs.prepare.outputs.artifact_label }}", "1.16.11")
                )
                subprocess.run(["bash", "-ec", script], cwd=root / "dist", check=True)
                self.assertTrue(
                    (
                        root / f"dist/mithka-1.16.11-linux-{arch}.AppImage.zsync"
                    ).is_file()
                )

    def test_linux_builder_keeps_and_validates_relative_zsync_output(self):
        script = (ROOT / "scripts/build-linux-appimage.sh").read_text()
        deploy = script[
            script.index("export LDAI_UPDATE_INFORMATION=") : script.index(
                'if find "$appdir"'
            )
        ]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "output directory").mkdir()
            tool = root / "linuxdeploy"
            tool.write_text(
                r"""#!/usr/bin/env bash
set -eu
image="${LDAI_OUTPUT:-$OUTPUT}"
printf '#!/bin/sh\necho "%s"\n' "$LDAI_UPDATE_INFORMATION" > "$image"
name="$(basename "$image")"
echo "Filename: $prefix$name" > "$name.zsync"
"""
            )
            tool.chmod(0o700)
            for arch, machine in (("x64", "x86_64"), ("arm64", "aarch64")):
                output = root / f"output directory/test-{arch}.AppImage"
                for prefix in ("", "wrong-"):
                    env = dict(
                        os.environ,
                        tool=str(tool),
                        output=str(output),
                        prefix=prefix,
                        appdir=directory,
                        work=directory,
                        desktop="test.desktop",
                        repository_root=str(ROOT),
                        architecture=arch,
                        appimage_arch=machine,
                    )
                    result = subprocess.run(
                        ["bash", "-ec", "libraries=()\n" + deploy],
                        cwd=root,
                        env=env,
                        capture_output=True,
                        text=True,
                    )
                    if prefix:
                        self.assertNotEqual(result.returncode, 0)
                        self.assertIn("different AppImage", result.stderr)
                    else:
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertTrue(Path(str(output) + ".zsync").is_file())

    def test_hap_uses_the_pinned_source_and_finishes_before_publication(self):
        hap = WORKFLOW.split("\n  build-ohos:")[1].split("\n  release:")[0]
        self.assertIn("ref: ${{ inputs.source_commit || github.sha }}", hap)
        check = program("Install host tools for the native codec build").split(
            "apt-get"
        )[0]
        with tempfile.TemporaryDirectory() as directory:
            git = Path(directory) / ".git"
            git.mkdir()
            for sha in (SOURCE, CONTROLLER):
                (git / "HEAD").write_text(sha + "\n")
                result = subprocess.run(
                    ["bash", "-ec", check],
                    cwd=directory,
                    env=dict(os.environ, SOURCE_COMMIT=SOURCE),
                )
                self.assertEqual(result.returncode == 0, sha == SOURCE)
        self.assertIn(
            "needs: [prepare, build, build-desktop, build-ohos]",
            WORKFLOW.split("\n  release:")[1],
        )

    def test_draft_verification_uses_the_action_release_id_not_published_tag_lookup(
        self,
    ):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "release-assets").mkdir()
            (root / "release-assets/release-manifest.json").write_text(
                '{"files":{"artifact.zip":{"size":100,"sha256":"' + "c" * 64 + '"}}}'
            )
            (root / "bin").mkdir()
            gh = root / "bin/gh"
            gh.write_text("""#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
with open(os.environ["CALLS"], "a") as output:
    output.write(json.dumps(args) + "\\n")
if any("releases/tags/" in value for value in args):
    sys.exit(4) # GitHub's tag endpoint cannot see an unpublished draft.
assert "repos/iebb/mithka/releases/7" in args
if "PATCH" in args:
    payload = json.load(sys.stdin)
    assert payload == {"target_commitish":"master","draft":False,"prerelease":False,"make_latest":"true"}
    print("{}")
else:
    print(json.dumps({"id":7,"tag_name":"v1.8.8","draft":True,"assets":[{"name":"artifact.zip","size":100,"digest":"sha256:"+"c"*64}]}))
""")
            gh.chmod(0o700)
            env = dict(
                os.environ,
                PATH=f"{root / 'bin'}:{os.environ['PATH']}",
                RELEASE_TAG="v1.8.8",
                RELEASE_ID="7",
                CALLS=str(root / "calls"),
            )
            result = subprocess.run(
                ["bash", "-c", program("Verify and publish the store GitHub release")],
                cwd=root,
                env=env,
                capture_output=True,
                text=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            calls = [
                json.loads(line) for line in (root / "calls").read_text().splitlines()
            ]
            self.assertEqual(len(calls), 2)
            self.assertIn("PATCH", calls[1])

    def run_program(self, name, overrides=None):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "pubspec.yaml").write_text("version: 1.8.8+296\n")
            (root / "android").mkdir()
            (root / "android/version-code.txt").write_text("1000\n")
            (root / "scripts").mkdir()
            (root / "scripts/android-version-code.sh").write_text(
                "cat android/version-code.txt\n"
            )
            (root / "bin").mkdir()
            git = root / "bin/git"
            git.write_text("""#!/bin/bash
printf '%s\\n' "$*" >> "$CALLS"
case "$1" in
 rev-parse)
   if [ "$2" = 'HEAD' ]; then printf '%s\\n' "$FAKE_HEAD"; else printf '%s\\n' "$FAKE_TAG_TARGET"; fi ;;
 ls-remote) exit "$FAKE_TAG_MISSING" ;;
 fetch|config|tag|push) exit 0 ;;
 *) exit 1 ;;
esac
""")
            git.chmod(0o700)
            env = dict(
                os.environ,
                PATH=f"{root / 'bin'}:{os.environ['PATH']}",
                SOURCE_COMMIT=SOURCE,
                STORE_SOURCE_COMMIT=SOURCE,
                GITHUB_SHA=CONTROLLER,
                GITHUB_REF="refs/heads/master",
                GITHUB_REF_NAME="master",
                GITHUB_REPOSITORY="iebb/mithka",
                GITHUB_EVENT_NAME="workflow_dispatch",
                DESKTOP_TEST_ONLY="false",
                OHOS_TEST_ONLY="false",
                GITHUB_OUTPUT=str(root / "output"),
                RELEASE_TAG="v1.8.8",
                CALLS=str(root / "calls"),
                FAKE_HEAD=SOURCE,
                FAKE_TAG_TARGET=SOURCE,
                FAKE_TAG_MISSING="0",
            )
            env.update(overrides or {})
            result = subprocess.run(
                ["bash", "-c", program(name)],
                env=env,
                cwd=root,
                capture_output=True,
                text=True,
            )
            output = (root / "output").read_text() if (root / "output").exists() else ""
            calls = (root / "calls").read_text() if (root / "calls").exists() else ""
            return (
                result.returncode,
                dict(line.split("=", 1) for line in output.splitlines()),
                calls,
            )

    def test_store_snapshot_keeps_the_submitted_patch_and_actual_source_not_controller(
        self,
    ):
        code, output, _calls = self.run_program("Read version from pubspec.yaml")
        self.assertEqual(code, 0)
        self.assertEqual(output["app_version"], "1.8.8")
        self.assertEqual(output["release_tag"], "v1.8.8")
        self.assertEqual(output["prerelease"], "false")
        self.assertEqual(output["short_sha"], SOURCE[:7])
        self.assertEqual(output["android_version_code"], "1000")

    def test_nightly_keeps_its_existing_prerelease_channel(self):
        code, output, _calls = self.run_program(
            "Read version from pubspec.yaml",
            {
                "STORE_SOURCE_COMMIT": "",
                "SOURCE_COMMIT": CONTROLLER,
                "FAKE_HEAD": CONTROLLER,
                "GITHUB_REF": "refs/heads/nightly",
                "GITHUB_REF_NAME": "nightly",
            },
        )
        self.assertEqual(code, 0)
        self.assertTrue(output["release_tag"].startswith("v1.8.8-nightly."))
        self.assertEqual(output["prerelease"], "true")
        self.assertEqual(output["short_sha"], CONTROLLER[:7])

    def test_macos_hotfix_only_builds_the_affected_platform(self):
        code, output, _calls = self.run_program(
            "Read version from pubspec.yaml", {"MACOS_ONLY": "true"}
        )
        self.assertEqual(code, 0)
        entries = json.loads(output["desktop_matrix"])["include"]
        self.assertEqual(len(entries), 1)
        self.assertEqual(entries[0]["platform"], "macos")
        self.assertEqual(entries[0]["os"], "macos-26")
        code, output, _calls = self.run_program("Read version from pubspec.yaml")
        self.assertEqual(code, 0)
        self.assertEqual(len(json.loads(output["desktop_matrix"])["include"]), 5)

    def test_macos_hotfix_requires_an_exact_master_store_snapshot(self):
        for override in (
            {"STORE_SOURCE_COMMIT": ""},
            {"GITHUB_REF": "refs/heads/nightly"},
            {"DESKTOP_TEST_ONLY": "true"},
            {"OHOS_TEST_ONLY": "true"},
        ):
            code, output, _calls = self.run_program(
                "Read version from pubspec.yaml", {"MACOS_ONLY": "true", **override}
            )
            self.assertNotEqual(code, 0)
            self.assertEqual(output, {})

    def test_macos_hotfix_rejects_missing_or_unrelated_artifacts(self):
        expected = ["mithka-1.13.11-20261127-macos-arm64.zip",
                    "mithka-1.13.11-20261127-macos-x64.zip"]
        for files, valid in ((expected, True), (expected[:1], False),
                             (expected + ["tooling.zip"], False),
                             ([expected[0], "unrelated.zip"], False)):
            with self.subTest(files=files), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                (root / "release-assets").mkdir()
                for name in files:
                    (root / "release-assets" / name).touch()
                result = subprocess.run(
                    ["bash", "-c", program("Verify and list artifacts")],
                    cwd=root,
                    env=dict(os.environ, MACOS_ONLY="true",
                             ARTIFACT_LABEL="1.13.11-20261127"),
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(result.returncode == 0, valid, result.stderr)

    def test_wrong_checkout_or_nonmaster_store_dispatch_cannot_name_a_release(self):
        for override in [
            {"FAKE_HEAD": CONTROLLER},
            {"GITHUB_REF": "refs/heads/release"},
            {"GITHUB_EVENT_NAME": "push"},
            {"DESKTOP_TEST_ONLY": "true"},
            {"OHOS_TEST_ONLY": "true"},
        ]:
            code, output, _calls = self.run_program(
                "Read version from pubspec.yaml", override
            )
            self.assertNotEqual(code, 0)
            self.assertEqual(output, {})

    def test_ohos_test_dispatch_is_a_prerelease_label_only(self):
        master_dispatch = {
            "STORE_SOURCE_COMMIT": "",
            "SOURCE_COMMIT": CONTROLLER,
            "FAKE_HEAD": CONTROLLER,
            "OHOS_TEST_ONLY": "true",
        }
        code, output, _calls = self.run_program(
            "Read version from pubspec.yaml", master_dispatch
        )
        self.assertEqual(code, 0)
        self.assertTrue(output["release_tag"].startswith("ohos-test-1.8.8-"))
        self.assertEqual(output["prerelease"], "true")
        self.assertEqual(output["make_latest"], "false")

        code, output, _calls = self.run_program(
            "Read version from pubspec.yaml",
            {**master_dispatch, "DESKTOP_TEST_ONLY": "true"},
        )
        self.assertNotEqual(code, 0)
        self.assertEqual(output, {})

    def test_existing_canonical_tag_is_verified_and_never_moved(self):
        code, _output, calls = self.run_program("Create release tag")
        self.assertEqual(code, 0)
        self.assertNotIn("push ", calls)
        self.assertNotIn("tag -", calls)
        code, _output, calls = self.run_program(
            "Create release tag", {"FAKE_TAG_TARGET": CONTROLLER}
        )
        self.assertNotEqual(code, 0)
        self.assertNotIn("push ", calls)

    def test_missing_store_tag_fails_and_legacy_new_tag_uses_normal_push(self):
        code, _output, calls = self.run_program(
            "Create release tag", {"FAKE_TAG_MISSING": "1"}
        )
        self.assertNotEqual(code, 0)
        self.assertNotIn("push ", calls)
        code, _output, calls = self.run_program(
            "Create release tag",
            {
                "FAKE_TAG_MISSING": "1",
                "STORE_SOURCE_COMMIT": "",
                "SOURCE_COMMIT": CONTROLLER,
                "FAKE_HEAD": CONTROLLER,
            },
        )
        self.assertEqual(code, 0)
        self.assertIn("push origin refs/tags/v1.8.8", calls)
        self.assertNotIn("--force", calls)


if __name__ == "__main__":
    unittest.main()
