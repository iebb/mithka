"""Open a public release, append verified platform files, then finalize by ID."""

import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time

REPO = "iebb/mithka"
TAG = re.compile(r"v(\d+\.\d+\.\d+)")
GROUPS = {
    "android-arm64-v8a": ["android-arm64-v8a.apk"],
    "android-armeabi-v7a": ["android-armeabi-v7a.apk"],
    "macos-universal": ["macos-arm64.zip", "macos-x64.zip"],
    "ohos-arm64": ["ohos-arm64.hap"],
}
for arch in ("arm64", "x64"):
    GROUPS[f"windows-{arch}"] = [f"windows-{arch}.zip", f"windows-{arch}-setup.exe"]
    GROUPS[f"linux-{arch}"] = [
        f"linux-{arch}.{ext}" for ext in ("tar.gz", "AppImage", "AppImage.zsync")
    ]


def api(path, payload=None, missing_ok=False):
    args = ["gh", "api", f"repos/{REPO}/releases/{path}".rstrip("/")]
    if payload is not None:
        args += ["--method", "PATCH" if path else "POST", "--input", "-"]
    result = subprocess.run(
        args,
        input=json.dumps(payload) if payload else None,
        capture_output=True,
        text=True,
    )
    if result.returncode:
        if missing_ok and "HTTP 404" in result.stderr:
            return None
        raise RuntimeError(f"GitHub release request failed for {path}")
    return json.loads(result.stdout)


def verify_tag(tag, source):
    if not TAG.fullmatch(tag) or not re.fullmatch("[a-f0-9]{40}", source):
        raise ValueError("invalid release identity")
    ref = f"refs/tags/{tag}"
    lines = subprocess.check_output(
        ["git", "ls-remote", "--tags", "origin", ref, ref + "^{}"], text=True
    )
    refs = {name: sha for sha, name in (line.split() for line in lines.splitlines())}
    if refs.get(ref + "^{}", refs.get(ref)) != source:
        raise ValueError("missing release tag or wrong source")


def pending(source):
    return (
        f"<!-- mithka-packages {source} -->\n"
        "Packages are being built. Downloads appear as each platform finishes.\n"
        f"[Source](https://github.com/{REPO}/commit/{source})\n"
        "<!-- /mithka-packages -->"
    )


def is_nightly():
    # The tag identifies the version only. Every publication step must
    # explicitly agree on the channel, including retries and store recovery.
    channel = os.environ.get("PRERELEASE")
    if channel not in ("true", "false"):
        raise ValueError("missing or invalid release channel")
    return channel == "true"


def check(release, tag, source, release_id=None):
    if (
        release["tag_name"] != tag
        or release["draft"]
        or release["prerelease"] != is_nightly()
        or (release_id and str(release["id"]) != release_id)
        or pending(source) not in (release["body"] or "").replace("\r\n", "\n")
    ):
        raise ValueError("unexpected release identity, channel or publication state")
    return release


def open_release(tag, source):
    verify_tag(tag, source)
    nightly = is_nightly()
    release = api(f"tags/{tag}", missing_ok=True)
    if release is None:
        release = api(
            "",
            {
                "tag_name": tag,
                "target_commitish": "nightly" if nightly else "master",
                "name": f"{tag} Nightly" if nightly else f"Mithka {tag[1:]}",
                "body": pending(source),
                "draft": False,
                "prerelease": nightly,
                "make_latest": "false",
            },
        )
    return check(release, tag, source)["id"]


def metadata(path):
    if not path.is_file() or path.is_symlink() or not path.stat().st_size:
        raise ValueError(f"invalid release file {path}")
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return path.stat().st_size, "sha256:" + digest.hexdigest()


def matches(release, path, expected):
    assets = [asset for asset in release["assets"] if asset["name"] == path.name]
    if not assets:
        return False
    if len(assets) != 1 or (assets[0]["size"], assets[0].get("digest")) != expected:
        raise ValueError(f"refusing to replace a different asset {path.name}")
    return True


def upload(tag, path, read):
    expected = metadata(path)
    for attempt in range(4):
        if matches(read(), path, expected):
            return
        if attempt == 3:
            raise RuntimeError(f"could not verify upload of {path.name}")
        # No --clobber. A concurrent upload or interrupted response is
        # reconciled by reading the exact asset's digest on the next pass.
        status = subprocess.run(["gh", "release", "upload", tag, str(path), "-R", REPO])
        if status.returncode:
            time.sleep(2**attempt)


def package_paths(group, label, root):
    paths = [root / f"mithka-{label}-{suffix}" for suffix in GROUPS[group]]
    if group == "macos-universal":
        feeds = [p.with_suffix(".xml") for p in paths]
        if any(feed.exists() for feed in feeds):
            paths.extend(feeds)
    return paths


def publish_group(tag, label, group, root, read):
    paths = package_paths(group, label, root)
    for path in paths:
        if not path.is_file() or path.is_symlink() or not path.stat().st_size:
            raise ValueError(f"incomplete {group} package")
    for path in paths:
        upload(tag, path, read)


def finish(tag, source, release_id, label, root, notes, read):
    files = {p.name: p for p in root.iterdir()}
    manifest = files.pop("release-manifest.json", None)
    groups = set(GROUPS)
    if os.environ.get("MACOS_ONLY") == "true":
        groups = {"macos-universal"}
    elif f"mithka-{label}-ohos-arm64.hap" not in files:
        groups.remove("ohos-arm64")
    expected = {p.name for group in groups for p in package_paths(group, label, root)}
    if files.keys() != expected:
        raise ValueError("unexpected package set")
    release = read()
    for path in files.values():
        if not matches(release, path, metadata(path)):
            raise ValueError(f"missing uploaded asset {path.name}")
    if manifest:
        upload(tag, manifest, read)
    release = read()
    body = (
        release["body"].replace("\r\n", "\n").replace(pending(source), notes.strip(), 1)
    )
    api(
        release_id,
        {
            "body": body,
            "target_commitish": "nightly" if release["prerelease"] else "master",
            "name": os.environ["RELEASE_NAME"],
            "make_latest": "false" if release["prerelease"] else "true",
        },
    )


def main(action, tag, source, *args):
    if os.environ["GITHUB_REPOSITORY"] != REPO:
        raise ValueError("only the canonical repository may publish packages")
    if action == "open":
        release_id = open_release(tag, source)
        if os.environ.get("GITHUB_OUTPUT"):
            with open(os.environ["GITHUB_OUTPUT"], "a") as out:
                print(f"release_id={release_id}", file=out)
        print(f"https://github.com/{REPO}/releases/tag/{tag}")
        return
    verify_tag(tag, source)
    release_id, label = os.environ["RELEASE_ID"], os.environ["ARTIFACT_LABEL"]
    version = re.escape(TAG.fullmatch(tag)[1])
    suffix = rf"-nightly-[0-9]{{8}}-{source[:7]}" if is_nightly() else r"-[0-9]{8}"
    valid = re.fullmatch(version + suffix, label)
    if not release_id.isdigit() or not valid:
        raise ValueError("invalid release ID or artifact label")

    def read():
        return check(api(release_id), tag, source, release_id)

    if action == "upload":
        publish_group(tag, label, args[0], Path("dist"), read)
    elif action == "finish":
        finish(
            tag,
            source,
            release_id,
            label,
            Path("release-assets"),
            Path("release-notes.md").read_text(),
            read,
        )
    else:
        raise ValueError("unexpected package operation")


if __name__ == "__main__":
    main(*sys.argv[1:])
