"""Run the macOS store setup's package step against a fake Flutter."""

import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SOURCE = (ROOT / "ci_scripts/macos_post_clone.sh").read_text()


def function(name):
    return re.search(rf"(?ms)^{name}\(\) \{{\n.*?^\}}\n", SOURCE)[0]


class MacosPackageRetryTest(unittest.TestCase):
    def configure(self, failures):
        call = re.search(r"(?m)^retry \d+ \d+ configure_macos_build$", SOURCE)[0]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            packages = root / "build/macos/SourcePackages"
            packages.mkdir(parents=True)
            flutter = root / "flutter"
            # A build fails while the damaged archive exists or failures remain.
            flutter.write_text(
                "#!/bin/sh\n"
                'echo "$1" >> calls\n'
                '[ "$1" = build ] || exit 0\n'
                "[ ! -e build/macos/SourcePackages/damaged ] || exit 74\n"
                "left=$(cat failures)\n"
                '[ "$left" -gt 0 ] || exit 0\n'
                "echo $((left - 1)) > failures\n"
                "mkdir -p build/macos/SourcePackages\n"
                "touch build/macos/SourcePackages/damaged\n"
                "exit 74\n"
            )
            flutter.chmod(0o700)
            (root / "failures").write_text(str(failures))
            script = "\n".join(
                [
                    "set -eu",
                    "sleep() { :; }",
                    function("retry"),
                    function("configure_macos_build"),
                    call,
                ]
            )
            result = subprocess.run(
                ["sh", "-c", script],
                cwd=root,
                env={
                    "PATH": f"{root}{os.pathsep}/usr/bin:/bin",
                    "APP_VERSION": "1.18.1",
                    "APP_BUILD_NUMBER": "7",
                    "GIT_COMMIT": "abcdef0",
                },
                capture_output=True,
                text=True,
            )
            return result, (root / "calls").read_text().split()

    def test_a_clean_run_builds_once(self):
        result, calls = self.configure(failures=0)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls, ["build"])

    def test_a_damaged_download_is_cleared_before_the_next_attempt(self):
        result, calls = self.configure(failures=1)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls, ["build", "pub", "build"])

    def test_a_lasting_failure_still_stops_the_upload(self):
        result, calls = self.configure(failures=9)
        self.assertEqual(result.returncode, 74)
        self.assertEqual(calls.count("build"), 3)


if __name__ == "__main__":
    unittest.main()
