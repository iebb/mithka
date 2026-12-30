"""Execute the actual workflow guards with a credential-free GitHub API stand-in."""

import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = (ROOT / ".github/workflows/quality.yml").read_text()


def step_script(name):
    block = re.search(
        rf"      - name: {name}\n.*?        run: \|\n(.*?)(?=\n      - )",
        WORKFLOW,
        re.S,
    )[1]
    return textwrap.dedent(block)


GUARD = step_script("Verify requested release source")
REUSE = step_script("Find the passed Quality run for these sources")
SOURCE = "a" * 40


class QualityReleaseSourceTest(unittest.TestCase):
    def invoke(self, values=None, merge_base=SOURCE, api_status=0):
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "gh"
            seen = Path(directory) / "called"
            executable.write_text(
                "#!/bin/bash\n"
                + 'printf "%s\\n" "$@" > "$GUARD_CALL_PATH"\n'
                + 'printf "%s\\n" "$FAKE_MERGE_BASE"\nexit "$FAKE_API_STATUS"\n'
            )
            executable.chmod(0o700)
            env = dict(
                os.environ,
                PATH=f"{directory}:{os.environ['PATH']}",
                QUALITY_SOURCE_COMMIT=SOURCE,
                GITHUB_REPOSITORY="iebb/mithka",
                GITHUB_EVENT_NAME="workflow_dispatch",
                GITHUB_WORKFLOW="App Store Review Submission",
                GITHUB_REF="refs/heads/master",
                GUARD_CALL_PATH=str(seen),
                FAKE_MERGE_BASE=merge_base,
                FAKE_API_STATUS=str(api_status),
            )
            env.update(values or {})
            result = subprocess.run(
                ["bash", "-c", GUARD], env=env, capture_output=True, text=True
            )
            return result.returncode, seen.read_text() if seen.exists() else None

    def test_normal_pr_and_push_gates_keep_the_event_source_and_make_no_api_override(
        self,
    ):
        for event in ["pull_request", "push", "workflow_dispatch"]:
            status, called = self.invoke(
                {"QUALITY_SOURCE_COMMIT": "", "GITHUB_EVENT_NAME": event}
            )
            self.assertEqual(status, 0)
            self.assertIsNone(called)

    def test_uploaded_ancestor_can_be_checked_even_when_master_has_advanced(self):
        status, called = self.invoke()
        self.assertEqual(status, 0)
        self.assertIn(f"repos/iebb/mithka/compare/{SOURCE}...master", called)
        status, _called = self.invoke({"GITHUB_WORKFLOW": "🚀 Multi-platform Releases"})
        self.assertEqual(status, 0)

    def test_pr_fork_other_caller_or_nonmaster_cannot_override_the_tested_source(self):
        for key, value in [
            ("GITHUB_EVENT_NAME", "pull_request"),
            ("GITHUB_REPOSITORY", "other/mithka"),
            ("GITHUB_WORKFLOW", "Quality"),
            ("GITHUB_REF", "refs/heads/nightly"),
        ]:
            status, called = self.invoke({key: value})
            self.assertNotEqual(status, 0)
            self.assertIsNone(called)

    def test_nonancestor_malformed_sha_and_failed_api_are_rejected(self):
        self.assertNotEqual(self.invoke(merge_base="b" * 40)[0], 0)
        self.assertNotEqual(self.invoke(api_status=1)[0], 0)
        for value in ["master", "abc123", "a" * 39, "a" * 40 + "; exit 0"]:
            status, called = self.invoke({"QUALITY_SOURCE_COMMIT": value})
            self.assertNotEqual(status, 0)
            self.assertIsNone(called)


class QualityReuseTest(unittest.TestCase):
    """Releases may skip the suite only for sources that Quality passed."""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        self.git("init", "-q", "-b", "master")
        self.write("pubspec.yaml", "name: mithka\nversion: 1.18.0\ndependencies:\n")
        self.write("android/version-code.txt", "400\n")
        self.write("lib/main.dart", "void main() {}\n")
        self.master = self.commit("master")

    def git(self, *args):
        return subprocess.run(
            ["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args],
            cwd=self.repo,
            check=True,
            capture_output=True,
            text=True,
        ).stdout.strip()

    def write(self, name, text):
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def commit(self, message):
        self.git("add", "-A")
        self.git("commit", "-q", "--allow-empty", "-m", message)
        return self.git("rev-parse", "HEAD")

    def bump(self, extra=""):
        self.write(
            "pubspec.yaml", f"name: mithka\nversion: 1.18.1\ndependencies:\n{extra}"
        )
        self.write("android/version-code.txt", "401\n")

    def run_of(self, sha, **values):
        return {
            "head_sha": sha,
            "head_branch": "master",
            "head_repository": {"full_name": "iebb/mithka"},
            "path": ".github/workflows/quality.yml",
            "event": "push",
            "run_number": 7,
            "conclusion": "success",
            "html_url": "https://example.invalid/run/7",
            **values,
        }

    def reused(self, runs, api_status=0):
        tools = self.root / "bin"
        tools.mkdir(exist_ok=True)
        (self.root / "runs.json").write_text(json.dumps({"workflow_runs": runs}))
        (tools / "gh").write_text(
            f'#!/bin/bash\ncat "{self.root}/runs.json"\nexit {api_status}\n'
        )
        (tools / "gh").chmod(0o700)
        output = self.root / "output"
        output.write_text("")
        result = subprocess.run(
            ["bash", "-c", REUSE],
            cwd=self.repo,
            env=dict(
                os.environ,
                PATH=f"{tools}:{os.environ['PATH']}",
                GITHUB_REPOSITORY="iebb/mithka",
                GITHUB_OUTPUT=str(output),
                GITHUB_STEP_SUMMARY=str(self.root / "summary"),
            ),
            capture_output=True,
            text=True,
        )
        if api_status == 0:
            self.assertEqual(result.returncode, 0, result.stderr)
        return output.read_text().strip()

    def test_the_tested_master_commit_itself_is_reused(self):
        self.assertEqual(
            self.reused([self.run_of(self.master)]),
            "run=https://example.invalid/run/7",
        )
        self.assertTrue(
            self.reused([self.run_of(self.master, event="workflow_dispatch")])
        )

    def test_a_store_snapshot_reuses_its_master_parent(self):
        self.bump()
        self.write("distribution/app-store/release-notes-1.18.1.json", "{}\n")
        self.commit("chore: prepare store release 1.18.1")
        self.assertTrue(self.reused([self.run_of(self.master)]))

    def test_a_nightly_merge_reuses_its_master_parent(self):
        self.git("checkout", "-q", "--orphan", "nightly")
        self.write("lib/main.dart", "void main() { /* yesterday */ }\n")
        self.commit("nightly")
        self.git(
            "merge",
            "-q",
            "--no-commit",
            "-s",
            "ours",
            "--allow-unrelated-histories",
            "master",
        )
        self.git("checkout", "-q", "master", "--", ".")
        self.bump()
        self.commit("chore: sync nightly 1.18.1")
        self.assertEqual(self.git("rev-parse", "HEAD^2"), self.master)
        self.assertTrue(self.reused([self.run_of(self.master)]))

    def test_any_other_change_runs_the_full_suite(self):
        many = {f"lib/generated_{index}.dart": "x\n" for index in range(3000)}
        for name, changes in {
            "code": {"lib/main.dart": "void main() { print(1); }\n"},
            "many files": many,
            "workflow": {".github/workflows/quality.yml": "name: Quality\n"},
            "nested notes": {"distribution/app-store/release-notes-1/a.json": "{}\n"},
            "similar name": {"packages/x/pubspec.yaml": "version: 2\n"},
        }.items():
            with self.subTest(name):
                self.git("checkout", "-q", "-B", "candidate", self.master)
                self.bump()
                for path, text in changes.items():
                    self.write(path, text)
                self.commit(name)
                self.assertEqual(self.reused([self.run_of(self.master)]), "")

    def test_a_dependency_change_in_the_version_file_runs_the_full_suite(self):
        self.bump(extra="  http: any\n")
        self.commit("chore: sync nightly 1.18.1")
        self.assertEqual(self.reused([self.run_of(self.master)]), "")

    def test_only_a_passed_trusted_master_run_counts(self):
        for values in [
            {"conclusion": "failure"},
            {"conclusion": "cancelled"},
            {"conclusion": None},
            {"event": "pull_request"},
            {"head_branch": "nightly"},
            {"head_repository": {"full_name": "other/mithka"}},
            {"path": ".github/workflows/sync-nightly.yml"},
            {"head_sha": "b" * 40},
        ]:
            with self.subTest(values):
                self.assertEqual(self.reused([self.run_of(self.master, **values)]), "")
        self.assertEqual(self.reused([]), "")

    def test_a_newer_failure_overrides_an_older_pass(self):
        older = self.run_of(self.master)
        newer = self.run_of(self.master, run_number=8, conclusion="failure")
        self.assertEqual(self.reused([newer, older]), "")
        self.assertEqual(self.reused([older, newer]), "")

    def test_a_failed_lookup_reports_no_reusable_run(self):
        self.assertEqual(self.reused([self.run_of(self.master)], api_status=1), "")

    def test_only_release_callers_look_and_every_later_step_depends_on_the_result(self):
        lookup, *later = WORKFLOW.split("      - name: Find the passed Quality run")[
            1
        ].split("\n      - ")
        self.assertIn("github.event_name != 'pull_request'", lookup)
        self.assertIn("inputs.flutter_upgrade != true", lookup)
        self.assertIn(
            "!contains(github.workflow_ref, '/.github/workflows/quality.yml@')", lookup
        )
        self.assertIn("continue-on-error: true", lookup)
        self.assertGreater(len(later), 15)
        for step in later:
            self.assertRegex(
                step, r"(?m)^        if: steps\.reuse\.outputs\.run == ''( && |$)"
            )

    def test_every_caller_grants_the_lookup_permission(self):
        for path in (ROOT / ".github/workflows").glob("*.yml"):
            text = path.read_text()
            if "uses: ./.github/workflows/quality.yml" not in text:
                continue
            with self.subTest(path.name):
                job = re.search(
                    r"(?ms)^  \w[\w-]*:\n(?:(?!^  \w).)*?uses: \./\.github/workflows/quality\.yml",
                    text,
                )[0]
                granted = (
                    job if "    permissions:\n" in job else text.split("\njobs:")[0]
                )
                self.assertRegex(granted, r"\n +actions: (read|write)\n")


if __name__ == "__main__":
    unittest.main()
