"""Retry only the Android compilation step when Maven Central throttles Gradle."""

import re
import subprocess
import sys
import time

THROTTLED = re.compile(
    rb"Could not (?:GET|HEAD) 'https://repo\.maven\.apache\.org/.*?Received status code 429\b"
)


def build(args, delays=(60, 180)):
    if not args or args[0] not in ("apk", "appbundle"):
        raise SystemExit("Expected apk or appbundle")
    # Output stays streamed to the runner. Avoid storing logs or repeating
    # the command line, which may include private dart-defines.
    for delay in (*delays, None):
        with subprocess.Popen(
            ["flutter", "build", *args],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        ) as child:
            throttled = False
            for line in child.stdout:
                sys.stdout.buffer.write(line)
                sys.stdout.buffer.flush()
                if THROTTLED.search(line):
                    throttled = True
            status = child.wait()
        if status == 0 or not throttled or delay is None:
            return status
        print(
            f"Maven Central returned HTTP 429. Retrying build in {delay}s.", flush=True
        )
        time.sleep(delay)


if __name__ == "__main__":
    sys.exit(build(sys.argv[1:]))
