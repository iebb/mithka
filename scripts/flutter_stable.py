"""Advance the pin only when all three Flutter SDK hosts agree on stable."""
import json
import re
from pathlib import Path
from urllib.request import urlopen

ROOT = "https://storage.googleapis.com/flutter_infra_release/releases"
PIN = Path(".fvmrc")


def stable(host):
    with urlopen(f"{ROOT}/releases_{host}.json", timeout=30) as response:
        manifest = json.load(response)
    revision = manifest["current_release"]["stable"]
    release = next(r for r in manifest["releases"]
                   if r["channel"] == "stable" and r["hash"] == revision)
    return revision, release["version"]


def parts(version):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Expected a stable Flutter version")
    return tuple(map(int, version.split(".")))


def main():
    releases = {stable(host) for host in ("linux", "macos", "windows")}
    if len(releases) != 1:
        raise SystemExit("Flutter stable has not rolled out to all hosts")
    _, version = releases.pop()
    config = json.loads(PIN.read_text())
    if parts(version) <= parts(config["flutter"]):
        return
    config["flutter"] = version
    PIN.write_text(json.dumps(config, separators=(",", ":")) + "\n")
    print(f"version={version}")


if __name__ == "__main__":
    main()
