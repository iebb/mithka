"""Exercise the Quality guard against small, real Git histories."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / ".github/scripts/regression_guard.py"
SUITE = "test/chat/header_test.dart"
ORIGINAL = """testWidgets('stable title', (tester) async {
  expect(title, original);
});
"""


class RegressionGuardTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.git("init", "-q", "-b", "master")
        self.git("config", "user.email", "fixture@example.invalid")
        self.git("config", "user.name", "fixture")
        self.write(SUITE, ORIGINAL)
        self.write(
            ".github/workflows/quality.yml",
            f"  flutter test {SUITE} --dart-define=I_DONT_FUCKING_CARE_ABOUT_TOS=true\n",
        )
        self.commit()
        self.base = self.git("rev-parse", "HEAD")

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root, text=True).strip()

    def write(self, filename, content):
        path = self.root / filename
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
        return path

    def commit(self):
        self.git("add", "-A")
        self.git("-c", "commit.gpgsign=false", "commit", "-qm", "fixture")

    def check(self, *args, success=True):
        result = subprocess.run(
            [sys.executable, str(SCRIPT), self.base, *args],
            cwd=self.root,
            capture_output=True,
            text=True,
            env=dict(os.environ, PATH=f"{self.root}:{os.environ['PATH']}"),
        )
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result.stderr

    def test_unrelated_addition_cannot_hide_deleted_duo_suite(self):
        (self.root / SUITE).unlink()
        self.write("test/other_test.dart", ORIGINAL.replace("stable", "different"))
        self.commit()
        self.assertIn("suite removed", self.check(success=False))

    def test_plain_move_keeps_coverage_but_losing_discovery_does_not(self):
        moved = self.root / "test/moved_test.dart"
        (self.root / SUITE).rename(moved)
        self.commit()
        self.check()
        moved.rename(self.root / "test/helper.dart")
        self.commit()
        self.assertIn("suite removed", self.check(success=False))

    def test_weakening_or_skipping_a_test_fails(self):
        for change, error in [
            (ORIGINAL.replace("expect(title, original);", ""), "fewer assertions"),
            (ORIGINAL.replace("testWidgets(", "unusedHelper("), "fewer tests"),
            (ORIGINAL.replace("});", "}, skip: true);"), "added skip"),
        ]:
            self.write(SUITE, change)
            self.commit()
            self.assertIn(error, self.check(success=False))

    def test_replay_runs_original_expectation_in_both_modes_and_cleans_up(self):
        candidate = ORIGINAL.replace("original", "changed")
        self.write(SUITE, candidate)
        self.commit()
        runner = self.write(
            "flutter",
            """#!/bin/sh
set -eu
for arg in "$@"; do
  case "$arg" in
    test/chat/baseline_*_test.dart) grep -q 'expect(title, original);' "$arg" || exit 17 ;;
  esac
done
echo "$@" >> runs
""",
        )
        runner.chmod(0o700)
        self.check("--replay")
        runs = (self.root / "runs").read_text().splitlines()
        self.assertEqual(len(runs), 2)
        self.assertIn("test/chat/baseline_", runs[0])
        self.assertNotIn("--dart-define", runs[0])
        self.assertIn("EXPECT_TOS_VIOLATIONS=true", runs[1])
        runner.write_text("#!/bin/sh\nexit 1\n")
        self.check("--replay", success=False)
        self.assertEqual((self.root / SUITE).read_text(), candidate)
        self.assertFalse(list(self.root.rglob("baseline_*")))

    def test_change_record_only_covers_its_exact_diff_and_needs_replacement(self):
        before = self.git("rev-parse", f"HEAD:{SUITE}")
        (self.root / SUITE).unlink()
        replacement = "test/next_test.dart"
        self.write(
            ".github/regression-changes.json",
            json.dumps(
                [
                    dict(
                        path=SUITE,
                        before=before,
                        after="deleted",
                        replacement=replacement,
                        reason="The new suite exercises the title during animated transitions.",
                    )
                ]
            ),
        )
        self.commit()
        self.check(success=False)
        self.write(replacement, ORIGINAL.replace("stable", "animated"))
        self.commit()
        self.check()
        self.write(SUITE, ORIGINAL)
        self.commit()
        self.base = self.git("rev-parse", "HEAD")
        (self.root / SUITE).unlink()
        self.commit()
        self.check(success=False)
