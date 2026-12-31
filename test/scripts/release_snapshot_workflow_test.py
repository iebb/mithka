"""Run the workflow's real snapshot/version/tag programs against fake Git."""

import os
import json
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile
import textwrap
import unittest
import zipfile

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

    def test_appimage_update_repository(self):
        script = (ROOT / "scripts/build-linux-appimage.sh").read_text()
        metadata = script[
            script.index("update_repository=") : script.index("export ARCH=")
        ]
        for override in ("", "another-owner/other-app"):
            repo = override or "iebb/mithka"
            result = subprocess.run(
                ["bash", "-euc", metadata + 'echo "$LDAI_UPDATE_INFORMATION"'],
                env=dict(
                    os.environ,
                    MITHKA_UPDATE_REPOSITORY=override,
                    desktop="/dev/stdout",
                    version="1.2.3",
                    architecture="x64",
                    appimage_arch="x86_64",
                ),
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertIn(
                f"X-AppImage-UpdateURL=https://github.com/{repo}\n", result.stdout
            )
            self.assertIn(
                f"gh-releases-zsync|{repo.replace('/', '|')}|latest|mithka-*-linux-x64.AppImage.zsync",
                result.stdout,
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
                        update_repository="iebb/mithka",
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
            "needs: [prepare, build, build-desktop, build-ohos, publish-ohos]",
            WORKFLOW.split("\n  release:")[1],
        )

    def test_each_matrix_publishes_before_finalization_and_tests_are_private(self):
        prepare, jobs = WORKFLOW.split("\n  build:\n")
        self.assertIn("!inputs.desktop_test_only && !inputs.ohos_test_only", prepare)
        self.assertIn("release_id: ${{ steps.open.outputs.release_id }}", prepare)
        android, rest = jobs.split("\n  build-desktop:\n")
        desktop, rest = rest.split("\n  build-ohos:\n")
        container, rest = rest.split("\n  publish-ohos:\n")
        publisher, final = rest.split("\n  release:\n")
        for matrix in (android, desktop):
            self.assertIn("if: needs.prepare.outputs.release_id != ''", matrix)
            self.assertIn(
                'upload "$RELEASE_TAG" "$SOURCE_COMMIT" "$PACKAGE_GROUP"', matrix
            )
        self.assertIn("contents: read", container)
        self.assertNotIn("GH_TOKEN:", container)
        self.assertIn("artifact-ids: ${{ needs.build-ohos.outputs.hap_id }}", publisher)
        self.assertIn('upload "$RELEASE_TAG" "$SOURCE_COMMIT" ohos-arm64', publisher)
        self.assertIn('finish "$RELEASE_TAG" "$SOURCE_COMMIT"', final)
        self.assertNotIn("delete-asset", WORKFLOW)
        sync = (ROOT / ".github/workflows/sync-nightly.yml").read_text()
        opening = sync.split("Open the versioned prerelease")[1].split(
            "Dispatch nightly releases"
        )[0]
        self.assertIn("if: steps.sync.outputs.changed == 'true'", opening)
        self.assertIn('github_packages.py open "$tag" "$SOURCE_COMMIT"', opening)
        self.assertIn('tag="v$VERSION"', opening)
        self.assertIn("PRERELEASE: 'true'", opening)
        self.assertIn("PRERELEASE: ${{ steps.version.outputs.prerelease }}", prepare)
        for job in (android, desktop, publisher, final):
            self.assertIn("PRERELEASE: ${{ needs.prepare.outputs.prerelease }}", job)
        store = (ROOT / ".github/workflows/weekly-store-release.yml").read_text()
        self.assertIn("PRERELEASE: 'false'", store)

    def test_missing_call_engine_is_reported_after_publishing(self):
        name = "Check that the desktop packages can make calls"
        final = WORKFLOW.split("\n  release:\n")[1]
        self.assertLess(
            final.index("- name: Notify Telegram channel"), final.index(name)
        )
        engines = {
            "linux-x64.tar.gz": "Mithka/lib/libntgcalls.so",
            "linux-arm64.tar.gz": "Mithka/lib/libntgcalls.so",
            "macos-arm64.zip": "Mithka.app/Contents/Frameworks/ntgcalls.framework/ntgcalls",
            "windows-x64.zip": "Mithka/ntgcalls.dll",
        }

        def check(present, without=(), source=""):
            with tempfile.TemporaryDirectory() as directory:
                assets = Path(directory) / "release-assets"
                assets.mkdir()
                for package in present:
                    path = assets / f"mithka-test-{package}"
                    member = "Mithka/other" if package in without else engines[package]
                    if package.endswith(".zip"):
                        with zipfile.ZipFile(path, "w") as archive:
                            archive.writestr(member, "")
                    else:
                        with tarfile.open(path, "w:gz") as archive:
                            archive.addfile(tarfile.TarInfo(member))
                result = subprocess.run(
                    ["bash", "-c", program(name)],
                    cwd=directory,
                    env=dict(
                        os.environ, ARTIFACT_LABEL="test", STORE_SOURCE_COMMIT=source
                    ),
                    capture_output=True,
                    text=True,
                )
                return result.returncode, result.stdout

        self.assertEqual(check(engines)[0], 0)
        self.assertEqual(check(["macos-arm64.zip"])[0], 0)
        for package in engines:
            with self.subTest(package):
                platform = package.split(".")[0]
                code, output = check(engines, {package})
                self.assertEqual(code, 1)
                self.assertIn(f"No call engine in: {platform}.", output)
                # The store coordinator needs this run to succeed.
                code, output = check(engines, {package}, SOURCE)
                self.assertEqual(code, 0)
                self.assertIn("::error title=Released without calls::", output)

    def test_windows_symbols_are_kept_but_never_published(self):
        desktop, rest = WORKFLOW.split("\n  build-desktop:\n")[1].split(
            "\n  build-ohos:\n"
        )
        self.assertLess(
            desktop.index("- name: Collect Windows debug symbols"),
            desktop.index("- name: Prune Windows release bundle"),
        )
        self.assertIn("name: symbols-windows-${{ matrix.architecture }}-", desktop)
        self.assertIn("'desktop-macos-*' || '!symbols-*' }}", rest)
        script = program("Collect Windows debug symbols").replace(
            "${{ matrix.architecture }}", "x64"
        )
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            build = root / "build/windows/x64"
            for name, text in {
                "runner/Release/mithka.exe": "",
                "runner/Release/mithka.pdb": "linker",
                "runner/mithka.dir/Release/mithka.pdb": "compiler",
                "runner/Release/record_windows_plugin.dll": "",
                "plugins/record_windows/Release/record_windows_plugin.pdb": "linker",
                "plugins/record_windows/record_windows_plugin.dir/Release/"
                "record_windows_plugin.pdb": "compiler",
                "runner/Release/tdjson.dll": "",
                "plugins/other/Release/unused.pdb": "linker",
            }.items():
                path = build / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)

            def collect():
                return subprocess.run(
                    ["bash", "-eo", "pipefail", "-c", script],
                    cwd=root,
                    env=dict(os.environ, RUNNER_TEMP=str(root)),
                    capture_output=True,
                    text=True,
                ).returncode

            self.assertEqual(collect(), 0)
            self.assertEqual(
                {path.name: path.read_text() for path in (root / "symbols").iterdir()},
                {"mithka.pdb": "linker", "record_windows_plugin.pdb": "linker"},
            )
            for path in (root / "symbols").iterdir():
                path.unlink()
            (build / "runner/Release/mithka.pdb").unlink()
            self.assertNotEqual(collect(), 0)

    def test_store_checks_leave_no_skipped_job_on_a_pull_request(self):
        checks = (ROOT / ".github/workflows/store-checks.yml").read_text()
        jobs = checks.split("\njobs:\n")[1]
        self.assertEqual(re.findall(r"^  ([\w-]+):$", jobs, re.M), ["tests"])
        self.assertNotRegex(jobs, r"(?m)^    if:")
        steps = re.split(r"\n      - ", jobs)
        credentials = [step for step in steps if "secrets." in step]
        self.assertEqual(len(credentials), 2)
        for step in credentials:
            self.assertIn("if: env.CHECK_CREDENTIALS == 'true'", step)

    def test_sync_pins_plain_tag_with_nightly_and_skips_reserved_patches(self):
        sync = (ROOT / ".github/workflows/sync-nightly.yml").read_text()
        script = textwrap.dedent(sync.split("id: sync\n        run: |\n")[1].split(
            "\n      - name: Open the versioned prerelease"
        )[0])
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            repo = root / "work"
            repo.mkdir()
            output = root / "output"

            def git(*args):
                return subprocess.check_output(
                    ["git", *args], cwd=repo, text=True, stderr=subprocess.PIPE
                ).strip()

            def run_sync(tested=None, status=0):
                output.write_text("")
                result = subprocess.run(
                    ["bash", "-eo", "pipefail", "-c", script], cwd=repo,
                    env=dict(
                        os.environ,
                        GITHUB_OUTPUT=str(output),
                        GITHUB_SHA=tested or git("rev-parse", "master"),
                    ),
                    text=True, capture_output=True,
                )
                self.assertEqual(result.returncode, status, result.stderr)
                return dict(line.split("=", 1) for line in output.read_text().splitlines())

            def push_master(name, raw_version=None):
                git("checkout", "master")
                (repo / name).write_text(name)
                if raw_version:
                    version.write_text(f"version: {raw_version}\n")
                git("add", name, "pubspec.yaml")
                git("commit", "-m", name)
                git("push", "origin", "master")
                return git("rev-parse", "master")

            git("init", "-b", "master")
            git("init", "--bare", str(root / "origin"))
            git("remote", "add", "origin", str(root / "origin"))
            git("config", "user.name", "Test")
            git("config", "user.email", "test@example.invalid")
            (repo / "android").mkdir()
            (repo / "android/version-code.txt").write_text("100\n")
            (repo / "scripts").mkdir()
            (repo / "scripts/android-version-code.sh").write_text("cat android/version-code.txt\n")
            version = repo / "pubspec.yaml"
            version.write_text("version: 1.8.4+123\n")
            git("add", ".")
            git("commit", "-m", "previous build")
            git("push", "origin", "master:nightly")
            for tag in ("v1.8.5", "store-v1.8.6", "v1.9.1-beta"):
                git("tag", tag)
            for master, expected in [("1.8.0", "1.8.7"), ("1.9.0", "1.9.0")]:
                git("checkout", "master")
                version.write_text(f"version: {master}+123\n")
                git("commit", "-am", "new changes")
                git("push", "origin", "master")
                result = run_sync()
                self.assertEqual(result["nightly_version"], expected)
                self.assertEqual(git("rev-parse", "origin/nightly"), result["nightly_commit"])
                remote = git("ls-remote", "origin", f"refs/tags/v{expected}^{{}}")
                self.assertEqual(remote.split()[0], result["nightly_commit"])
                self.assertEqual(run_sync()["changed"], "false")

            # A commit pushed while the gate ran was not tested by it.
            tested = push_master("tested")
            later = push_master("later")
            result = run_sync(tested)
            self.assertEqual(result["nightly_version"], "1.9.1")
            self.assertEqual(git("rev-parse", "origin/nightly^2"), tested)
            self.assertNotIn("later", git("ls-tree", "--name-only", "origin/nightly"))
            self.assertEqual(run_sync(tested)["changed"], "false")
            result = run_sync(later)
            self.assertEqual(result["nightly_version"], "1.9.2")
            self.assertEqual(git("rev-parse", "origin/nightly^2"), later)

            # A run queued behind a store release must not ship the old minor.
            queued = push_master("queued")
            released = push_master("released", "1.10.0+123")
            result = run_sync(queued)
            self.assertEqual(result["nightly_version"], "1.10.0")
            self.assertEqual(git("rev-parse", "origin/nightly^2"), released)

            # A manual run from another branch gated a commit master lacks.
            git("checkout", "-b", "topic", "master")
            git("commit", "--allow-empty", "-m", "topic")
            before = git("rev-parse", "origin/nightly")
            self.assertEqual(run_sync(git("rev-parse", "topic"), status=1), {})
            git("fetch", "origin", "nightly")
            self.assertEqual(git("rev-parse", "origin/nightly"), before)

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
 show) echo '2026-12-20' ;;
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
        self.assertEqual(output["release_tag"], "v1.8.8")
        self.assertEqual(output["artifact_label"], "1.8.8-nightly-20261220-bbbbbbb")
        self.assertEqual(output["make_latest"], "false")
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
