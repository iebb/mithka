"""Run the CI wrapper against a fake Flutter executable, without network access."""

import os
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch

build = runpy.run_path(
    str(Path(__file__).resolve().parents[2] / "scripts/android-build.py")
)["build"]


class AndroidBuildTest(unittest.TestCase):
    def test_retry_is_bounded_and_only_for_dependency_throttling(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            flutter = root / "flutter"
            flutter.write_text("""#!/bin/sh
echo "$*" >> "$CALLS"
case "$SCENARIO" in
  compile) echo 'Compilation failed'; exit 3 ;;
  unrelated) echo 'Upload failed with HTTP 429'; exit 4 ;;
  recover) if [ "$(wc -l < "$CALLS")" -gt 1 ]; then exit 0; fi ;;
esac
echo "Could not GET 'https://repo.maven.apache.org/maven2/a.pom'. Received status code 429 from server: Too Many Requests" >&2
if [ "$SCENARIO" = success ]; then exit 0; fi
exit 9
""")
            flutter.chmod(0o700)
            for scenario, result, attempts in [
                ("recover", 0, 2),
                ("persistent", 9, 3),
                ("compile", 3, 1),
                ("unrelated", 4, 1),
                ("success", 0, 1),
            ]:
                calls = root / scenario
                with (
                    self.subTest(scenario=scenario),
                    patch.dict(
                        os.environ,
                        PATH=f"{root}:/usr/bin:/bin",
                        CALLS=str(calls),
                        SCENARIO=scenario,
                    ),
                ):
                    self.assertEqual(build(["apk", "--release"], delays=(0, 0)), result)
                    self.assertEqual(
                        calls.read_text().splitlines(),
                        ["build apk --release"] * attempts,
                    )
