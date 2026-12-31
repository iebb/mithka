"""Check which platforms Platform builds compiles for a change."""

import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / ".github/scripts/platform_builds.py"
WORKFLOW = (ROOT / ".github/workflows/platform-builds.yml").read_text()
CONTROLLER = {
    ".github/workflows/platform-builds.yml",
    ".github/scripts/platform_builds.py",
}
MASTER = "refs/heads/master"

spec = importlib.util.spec_from_file_location("platform_builds", SCRIPT)
builds = importlib.util.module_from_spec(spec)
spec.loader.exec_module(builds)


def labels(selected):
    return [build["label"] for build in selected]


def platforms(event, *changed, ref=MASTER):
    return {build["platform"] for build in builds.select(event, ref, list(changed))}


def trigger_paths(event):
    block = re.search(rf"(?ms)^  {event}:\n(.*?)(?=^  ?\w)", WORKFLOW)[1]
    return re.findall(r"(?m)^      - '([^']+)'$", block)


def example(pattern):
    return pattern.replace("**", "some/file").replace("*", "x")


class SelectionTest(unittest.TestCase):
    def test_a_linux_change_builds_only_linux_even_with_a_workflow_edit(self):
        for path in [
            "linux/runner/my_application.cc",
            "scripts/test-linux-appimage.sh",
            "packages/mithka_call/patches/ntgcalls-linux-glib.patch",
            "packages/mithka_call/src/platform_linux_portal.cpp",
        ]:
            with self.subTest(path):
                self.assertEqual(platforms("push", path), {"linux"})
                self.assertEqual(platforms("push", *CONTROLLER, path), {"linux"})
        self.assertEqual(
            labels(builds.select("push", MASTER, ["linux/runner/main.cc"])),
            ["Linux x64 release", "Linux arm64 release"],
        )

    def test_the_first_matching_rule_decides_and_several_files_add_up(self):
        call = "packages/mithka_call/src/"
        self.assertEqual(platforms("push", call + "platform_macos.mm"), {"macos"})
        self.assertEqual(platforms("push", call + "platform_windows.cpp"), {"windows"})
        self.assertEqual(
            platforms("push", call + "engine.cpp"), {"linux", "macos", "windows"}
        )
        self.assertEqual(
            platforms("push", "android/settings.gradle.kts", "linux/runner/main.cc"),
            {"android", "linux"},
        )

    def test_shared_inputs_build_every_release(self):
        for path in [".fvmrc", "pubspec.lock", "packages/mithka_sticker/src/a.c"]:
            with self.subTest(path):
                self.assertEqual(len(builds.select("push", MASTER, [path])), 7)

    def test_workflow_only_unrelated_and_unknown_changes_build_everything(self):
        for changed in [[*CONTROLLER], ["README.md"], [], None]:
            with self.subTest(changed):
                self.assertEqual(len(builds.select("push", MASTER, changed)), 7)
                self.assertEqual(
                    len(builds.select("pull_request", "refs/pull/7/merge", changed)), 2
                )
        for event in ["workflow_dispatch", "schedule"]:
            self.assertEqual(len(builds.select(event, MASTER, None)), 7)

    def test_pull_requests_and_other_branches_never_get_a_release_build(self):
        everything = [example(pattern) for pattern, _ in builds.REVIEW_RULES]
        for event, ref, changed in [
            ("pull_request", "refs/pull/7/merge", everything),
            ("pull_request", MASTER, everything),
            ("pull_request", "refs/pull/7/merge", ["pubspec.lock"]),
            ("workflow_dispatch", "refs/heads/topic", None),
        ]:
            with self.subTest(event=event, ref=ref):
                selected = builds.select(event, ref, changed)
                self.assertEqual(len(selected), 2)
                self.assertTrue(all(build["release"] is False for build in selected))
        self.assertTrue(
            all(build["release"] for build in builds.select("push", MASTER, None))
        )

    def test_pull_requests_build_the_platform_they_change(self):
        self.assertEqual(platforms("pull_request", "android/app/a.kt"), {"android"})
        for path in [
            "ios/Runner/a.swift",
            "test/liquid_glass_bottom_bar_test.dart",
            "lib/app/main_tab_view.dart",
        ]:
            with self.subTest(path):
                self.assertEqual(platforms("pull_request", path), {"ios"})
        self.assertEqual(platforms("pull_request", "pubspec.yaml"), {"android", "ios"})

    def test_patterns_follow_the_workflow_filter_syntax(self):
        self.assertTrue(builds.matches("test/*glass*", "test/a_glass_b.dart"))
        self.assertFalse(builds.matches("test/*glass*", "test/chat/glass.dart"))
        self.assertTrue(builds.matches("ios/**", "ios/Runner/deep/a.swift"))
        self.assertFalse(builds.matches(".fvmrc", "xfvmrc"))


class WorkflowTest(unittest.TestCase):
    def test_trigger_paths_and_rules_cover_each_other(self):
        for event, rules in [
            ("pull_request", builds.REVIEW_RULES),
            ("push", builds.RELEASE_RULES),
        ]:
            paths = trigger_paths(event)
            self.assertGreater(len(paths), 10)
            self.assertLessEqual(CONTROLLER, set(paths))
            for path in set(paths) - CONTROLLER:
                with self.subTest(event=event, unselected_trigger=path):
                    self.assertTrue(builds.affected(rules, [example(path)]))
            for pattern, _ in rules:
                with self.subTest(event=event, untriggered_rule=pattern):
                    self.assertTrue(
                        any(builds.matches(path, example(pattern)) for path in paths)
                    )

    def test_a_pull_request_has_no_conditional_job_to_report_as_skipped(self):
        jobs = WORKFLOW.split("\njobs:\n")[1]
        self.assertEqual(re.findall(r"(?m)^  (\w+):$", jobs), ["plan", "build"])
        self.assertEqual(
            re.findall(r"(?m)^    if: (.*)$", jobs),
            [
                "github.event_name == 'pull_request' || github.repository == 'iebb/mithka'"
            ],
        )

    def test_a_run_replaces_only_the_same_build(self):
        # Cancelling a whole run would drop platforms the newer one leaves out.
        before_jobs, jobs = WORKFLOW.split("\njobs:\n")
        self.assertNotIn("concurrency:", before_jobs)
        self.assertRegex(jobs, r"group: platform-builds-.*\$\{\{ matrix\.label \}\}")

    def test_firebase_secrets_reach_only_release_steps(self):
        steps = WORKFLOW.split("\n      - ")
        users = [step for step in steps if "${{ secrets." in step]
        self.assertEqual(len(users), 2)
        for step in users:
            self.assertRegex(
                step, r"if: matrix\.platform == '\w+' && matrix\.release\n"
            )

    def test_the_flutter_upgrade_passes_the_firebase_clients(self):
        caller = (ROOT / ".github/workflows/flutter-stable.yml").read_text()
        for name in re.findall(r"\$\{\{ secrets\.(\w+) \}\}", WORKFLOW):
            self.assertIn(f"      {name}: ${{{{ secrets.{name} }}}}\n", caller)


class ChangedFilesTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.origin = self.root / "origin"
        self.origin.mkdir()
        self.git("init", "-q", "-b", "master")
        self.git("config", "uploadpack.allowAnySHA1InWant", "true")
        self.commits = [
            self.commit("README.md"),
            self.commit("android/settings.gradle.kts"),
            self.commit("lib/main.dart"),
            self.commit("linux/runner/main.cc"),
        ]

    def git(self, *args, cwd=None):
        return subprocess.run(
            ["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args],
            cwd=cwd or self.origin,
            check=True,
            capture_output=True,
            text=True,
        ).stdout.strip()

    def commit(self, name):
        path = self.origin / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(name)
        self.git("add", "-A")
        self.git("commit", "-q", "-m", name)
        return self.git("rev-parse", "HEAD")

    def run_script(self, event, ref, before=""):
        checkout = self.root / "checkout"
        self.git(
            "clone",
            "-q",
            "--depth=2",
            f"file://{self.origin}",
            str(checkout),
            cwd=self.root,
        )
        output = self.root / "output"
        subprocess.run(
            [sys.executable, str(SCRIPT)],
            cwd=checkout,
            env=dict(
                os.environ,
                GITHUB_EVENT_NAME=event,
                GITHUB_REF=ref,
                GITHUB_OUTPUT=str(output),
                BEFORE=before,
            ),
            check=True,
            capture_output=True,
        )
        name, value = output.read_text().strip().split("=", 1)
        self.assertEqual(name, "builds")
        return {build["platform"] for build in json.loads(value)}

    def test_a_push_includes_commits_before_the_shallow_checkout(self):
        self.assertEqual(
            self.run_script("push", MASTER, self.commits[0]), {"android", "linux"}
        )

    def test_an_unreadable_previous_commit_builds_every_platform(self):
        self.assertEqual(self.run_script("push", MASTER, "a" * 40), set(builds.ALL))

    def test_a_new_branch_push_builds_every_platform(self):
        self.assertEqual(self.run_script("push", MASTER, "0" * 40), set(builds.ALL))

    def test_a_pull_request_compares_its_merge_with_the_base(self):
        self.git("checkout", "-q", "-b", "topic", self.commits[0])
        self.commit("ios/Runner/a.swift")
        self.git("checkout", "-q", "master")
        self.git("merge", "-q", "--no-ff", "-m", "merge", "topic")
        self.assertEqual(self.run_script("pull_request", "refs/pull/7/merge"), {"ios"})


if __name__ == "__main__":
    unittest.main()
