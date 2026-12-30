#!/usr/bin/env python3
"""Choose the platform builds a change affects, for platform-builds.yml.

Pull requests, and manual runs off master, get credential-free builds. Master
gets release builds. The first rule that matches a changed file names the
platforms it affects. Without any match every build runs: that covers a manual
run, a Flutter upgrade, an edit to the workflow alone and an unreadable change
list.

The workflow keeps one job per build in a computed matrix instead of one
conditional job per platform, because a skipped job is a skipped check, and PR
publication accepts only successful checks.
"""

import json
import os
import re
import subprocess
import sys

APPLE = ("ios", "macos")
MOBILE = ("ios", "android")
DESKTOP = ("linux", "macos", "windows")
ALL = (*MOBILE, *DESKTOP)

REVIEW_BUILDS = [
    {
        "label": "Credential-free Android build",
        "platform": "android",
        "os": "ubuntu-latest",
        "timeout": 45,
        "abis": "arm64-v8a",
    },
    {
        "label": "Credential-free iOS build, native tests and glass captures",
        "platform": "ios",
        "os": "xcode-27",
        "timeout": 60,
    },
]
RELEASE_BUILDS = [
    {
        "label": "iOS release with Firebase",
        "platform": "ios",
        "os": "xcode-27",
        "timeout": 60,
    },
    {
        "label": "Android release with Firebase",
        "platform": "android",
        "os": "ubuntu-24.04",
        "timeout": 60,
        "abis": "arm64-v8a armeabi-v7a",
    },
    {
        "label": "Linux x64 release",
        "platform": "linux",
        "os": "ubuntu-24.04",
        "timeout": 90,
        "architecture": "x64",
        "library": "libtdjson.so",
    },
    {
        "label": "Linux arm64 release",
        "platform": "linux",
        "os": "ubuntu-24.04-arm",
        "timeout": 90,
        "architecture": "arm64",
        "library": "libtdjson.so",
        "flutter_source": "git",
    },
    {
        "label": "macOS universal release",
        "platform": "macos",
        "os": "macos-26",
        "timeout": 90,
        "architecture": "universal",
        "library": "libtdjson.dylib",
    },
    {
        "label": "Windows x64 release",
        "platform": "windows",
        "os": "windows-2022",
        "timeout": 90,
        "architecture": "x64",
        "library": "tdjson.dll",
    },
    {
        "label": "Windows arm64 release",
        "platform": "windows",
        "os": "windows-11-arm",
        "timeout": 90,
        "architecture": "arm64",
        "library": "tdjson.dll",
        "flutter_source": "git",
    },
]

# Patterns use the syntax of the workflow's own path filters: `*` stays within
# one directory and `**` does not. platform_builds_test.py keeps both lists in
# step.
REVIEW_RULES = [
    (".fvmrc", MOBILE),
    ("pubspec.*", MOBILE),
    ("android/**", ("android",)),
    ("scripts/android-build.py", ("android",)),
    ("scripts/build-tdjson-android.sh", ("android",)),
    ("scripts/tdjson-manifest.json", ("android",)),
    ("ios/**", ("ios",)),
    ("apple/**", ("ios",)),
    ("lib/app/liquid_glass_bottom_bar.dart", ("ios",)),
    ("lib/app/main_tab_view.dart", ("ios",)),
    ("test/*glass*", ("ios",)),
    ("test/helpers/glass_review_capture.dart", ("ios",)),
    ("packages/mithka_sticker/**", ("ios",)),
    ("third_party/video_player_avfoundation/**", ("ios",)),
    ("scripts/check-player.py", ("ios",)),
    ("scripts/apple_shipping_sdk.py", ("ios",)),
    ("scripts/check_ios_asset_catalog_size.sh", ("ios",)),
    ("test/scripts/apple_shipping_sdk_test.py", ("ios",)),
    (".github/workflows/ios-testflight.yml", ("ios",)),
]
RELEASE_RULES = [
    (".fvmrc", ALL),
    ("pubspec.lock", ALL),
    ("packages/mithka_sticker/**", ALL),
    ("scripts/check-player.py", ALL),
    ("android/gradle/wrapper/gradle-wrapper.properties", ("android",)),
    ("android/settings.gradle.kts", ("android",)),
    ("scripts/android-build.py", ("android",)),
    ("firebase.json", MOBILE),
    ("lib/firebase_options.dart", MOBILE),
    ("lib/platform/firebase_configuration.dart", MOBILE),
    ("scripts/verify_firebase_configuration.py", MOBILE),
    ("third_party/video_player_avfoundation/**", APPLE),
    ("linux/runner/**", ("linux",)),
    ("linux/appimage/**", ("linux",)),
    ("scripts/build-linux-appimage.sh", ("linux",)),
    ("scripts/test-linux-appimage.sh", ("linux",)),
    # Only the Linux builds compile the patched engine in this workflow.
    ("scripts/build-ntgcalls.sh", ("linux",)),
    ("scripts/ntgcalls-manifest.json", ("linux",)),
    ("packages/mithka_call/patches/**", ("linux",)),
    ("packages/mithka_call/src/platform_linux*", ("linux",)),
    ("packages/mithka_call/src/platform_macos.mm", ("macos",)),
    ("packages/mithka_call/src/platform_windows.cpp", ("windows",)),
    ("packages/mithka_call/**", DESKTOP),
]


def matches(pattern, path):
    expression = re.escape(pattern).replace(r"\*\*", ".*").replace(r"\*", "[^/]*")
    return re.fullmatch(expression, path) is not None


def affected(rules, changed):
    platforms = set()
    for path in changed or ():
        platforms.update(
            next((names for pattern, names in rules if matches(pattern, path)), ())
        )
    return platforms


def select(event, ref, changed):
    release = event != "pull_request" and ref == "refs/heads/master"
    builds = RELEASE_BUILDS if release else REVIEW_BUILDS
    platforms = affected(RELEASE_RULES if release else REVIEW_RULES, changed)
    return [
        {**build, "release": release}
        for build in builds
        if not platforms or build["platform"] in platforms
    ]


def git(*args):
    return subprocess.run(["git", *args], check=True, stdout=subprocess.PIPE).stdout


def changed_files(event, before):
    """Return the changed paths, or None when there is no readable change."""
    if event == "pull_request":
        base = "HEAD^1"
    elif event == "push" and re.fullmatch(r"(?!0{40})[0-9a-f]{40}", before):
        base = before
    else:
        return None
    try:
        if base == before:
            # A push can start outside the shallow checkout.
            git("fetch", "--quiet", "--no-tags", "--depth=1", "origin", base)
        names = git("diff", "--name-only", "--no-renames", "-z", base, "HEAD")
    except subprocess.CalledProcessError as error:
        print(f"Cannot read the change ({error}); building every platform.")
        return None
    return [name.decode() for name in names.split(b"\0") if name]


def main():
    event = os.environ["GITHUB_EVENT_NAME"]
    changed = changed_files(event, os.environ.get("BEFORE", ""))
    builds = select(event, os.environ["GITHUB_REF"], changed)
    print("Selected builds:", *(f"- {build['label']}" for build in builds), sep="\n")
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        output.write(f"builds={json.dumps(builds)}\n")


if __name__ == "__main__":
    sys.exit(main())
