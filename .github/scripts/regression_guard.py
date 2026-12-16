"""Compare tracked Flutter tests and replay the base versions against a PR."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from contextlib import ExitStack

POLICY = ".github/regression-changes.json"
# A first-pass warning for lost coverage, independent of whether the old
# behavior still passes today. The replay also catches same-size rewrites.
CALLS = {
    "tests": re.compile(rb"(?m)^\s*(?:test|testWidgets)\s*\("),
    "assertions": re.compile(rb"(?m)^\s*(?:await\s+)?(?:expect|expectLater|fail)\s*\("),
}
SKIPS = re.compile(rb"(?m)^[^/\n]*\bskip\s*:\s*(?!\s*false\b)")


def git(*args):
    return subprocess.check_output(["git", *args])


def tree(ref):
    files = {}
    for entry in git("ls-tree", "-rz", ref, "--", "test", POLICY).split(b"\0"):
        if not entry:
            continue
        header, name = entry.decode().split("\t", 1)
        mode, _, blob = header.split()
        if mode in ("100644", "100755") and (
            name.endswith("_test.dart") or name == POLICY
        ):
            files[name] = blob
    return files


def read(blob):
    return git("cat-file", "blob", blob)


def plan(base, head):
    before, after = tree(base), tree(head)
    # A change to .github/ already requires manual publication. A record must
    # be new in this diff and match both blobs, so it cannot waive a later edit.
    previous = json.loads(read(before[POLICY])) if POLICY in before else []
    current = json.loads(read(after[POLICY])) if POLICY in after else []
    exceptions = [entry for entry in current if entry not in previous]
    additions = {name: after[name] for name in after.keys() - before.keys()}
    failures, replay = [], {}
    for name, old in sorted(before.items()):
        new = after.get(name)
        if name == POLICY or old == new:
            continue
        if new is None:
            # Only credit a byte-for-byte move to another discoverable suite.
            moved = next(
                (
                    key
                    for key, blob in additions.items()
                    if blob == old and key.endswith("_test.dart")
                ),
                None,
            )
            if moved:
                del additions[moved]
                continue
        print(
            f"Changed regression suite {name!r} ({old} -> {new or 'deleted'})",
            flush=True,
        )
        record = next(
            (
                item
                for item in exceptions
                if item.get("path") == name
                and item.get("before") == old
                and item.get("after") == (new or "deleted")
            ),
            None,
        )
        if record:
            replacement = record.get("replacement", "")
            if (
                replacement in after
                and replacement.endswith("_test.dart")
                and after[replacement] != before.get(replacement)
                and record.get("reason", "").strip()
            ):
                exceptions.remove(record)
                print(f"  Manual review required for replacement {replacement!r}")
                continue
        if not new:
            failures.append(f"{name}: suite removed or no longer discoverable")
            continue
        original, candidate = read(old), read(new)
        for label, pattern in CALLS.items():
            was, now = len(pattern.findall(original)), len(pattern.findall(candidate))
            if now < was:
                failures.append(f"{name}: fewer {label} ({was} -> {now})")
        if len(SKIPS.findall(candidate)) > len(SKIPS.findall(original)):
            failures.append(f"{name}: added skip")
        replay[name] = original
    if exceptions:
        failures.append(
            "Unmatched regression change record or missing replacement tests/reason"
        )
    return failures, replay


def run_originals(replay, base):
    if not replay:
        return
    # Some suites register no tests in ordinary builds. Repeat the baseline
    # for the exact set that Quality also ran with the self-build flag.
    flag = "--dart-define=I_DONT_FUCKING_CARE_ABOUT_TOS=true"
    workflow = git("show", f"{base}:.github/workflows/quality.yml").decode()
    enabled = {
        word
        for line in workflow.splitlines()
        if flag in line.split()
        for word in line.split()
        if word.endswith("_test.dart")
    }
    # Keep relative imports and flutter_test_config.dart resolution intact.
    # Never overwrite a submitted file, including on failure or interruption.
    with ExitStack() as stack:
        paths = {}
        for name, source in replay.items():
            parent = Path(name).parent
            if parent.resolve() != parent.absolute():
                raise ValueError(f"Refusing a symlinked test directory: {parent}")
            with tempfile.NamedTemporaryFile(
                dir=parent, prefix="baseline_", suffix="_test.dart", delete=False
            ) as handle:
                path = Path(handle.name)
                stack.callback(path.unlink, missing_ok=True)
                handle.write(source)
            paths[name] = str(path.relative_to(Path.cwd()))
            print(f"Replay {name!r} as {paths[name]!r}", flush=True)
        command = ["flutter", "test", "--no-pub", "--concurrency=4"]
        # Keep a real default-build assertion even for an enabled-only suite.
        smoke = "test/build_flags_test.dart"
        subprocess.run([*command, smoke, *paths.values()], check=True)
        guarded = [path for name, path in paths.items() if name in enabled]
        if guarded:
            subprocess.run(
                [
                    *command,
                    flag,
                    "--dart-define=EXPECT_TOS_VIOLATIONS=true",
                    smoke,
                    *guarded,
                ],
                check=True,
            )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base")
    parser.add_argument(
        "--head", default="HEAD", help="compare another commit without replay"
    )
    parser.add_argument("--replay", action="store_true")
    args = parser.parse_args()
    if args.replay and args.head != "HEAD":
        parser.error("Replay requires the checked-out candidate")
    failures, replay = plan(args.base, args.head)
    for failure in failures:
        print(f"Regression guard: {failure!r}", file=sys.stderr)
    if failures:
        sys.exit(
            "Preserve coverage or document the reviewed replacement per .github/PR_REVIEW.md"
        )
    if args.replay:
        run_originals(replay, args.base)


if __name__ == "__main__":
    main()
