#!/usr/bin/env bash
# Only the standalone GitHub ZIP contains the sandboxed update installer.
set -euo pipefail
tools="${RUNNER_TEMP:?}/mithka-sparkle"
case "${1:-}" in
  fetch)
    mkdir -p "$tools"
    cd "$tools"
    curl -fsSL --retry 3 --proto '=https' --proto-redir '=https' \
      https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-2.11.0.tar.xz -o sparkle.tar.xz
    echo '34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e  sparkle.tar.xz' | shasum -a 256 -c -
    tar -xf sparkle.tar.xz
    ;;
  embed)
    app="$2"
    arch="$3"
    contents="$app/Contents"
    frameworks="$contents/Frameworks"
    test ! -e "$contents/_MASReceipt"
    test "$(lipo -archs "$contents/MacOS/Mithka")" = "$arch"
    test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$contents/Info.plist")" = ad.neko.mithka
    # Keep the original signatures on each Mach-O slice, including the XPC
    # installer. Never deep-sign arbitrary nested executables.
    framework="$frameworks/Sparkle.framework"
    ditto "$tools/Sparkle.framework" "$framework"
    while IFS= read -r -d '' file; do
      if [[ "$(lipo -archs "$file" 2>/dev/null || true)" == *" "* ]]; then
        lipo -thin "$arch" "$file" -output "$file"
      fi
    done < <(find "$framework" -type f -perm -111 -print0)
    codesign --verify --deep --strict "$framework"
    cp "$tools/LICENSE" "$contents/Resources/Sparkle-LICENSE.txt"
    bridge="$frameworks/MithkaZipUpdater.dylib"
    xcrun clang -arch "$arch" -mmacosx-version-min=12.0 -dynamiclib -fobjc-arc -fblocks \
      -Wall -Werror -F"$tools" -framework Sparkle -framework Cocoa \
      -Wl,-rpath,@loader_path -install_name @rpath/MithkaZipUpdater.dylib \
      macos/ZipUpdater/ZipUpdater.m -o "$bridge"
    codesign -f -s - "$bridge"
    python3 - "$contents/Info.plist" "$tools/zip.entitlements" <<'PY'
import base64, os, plistlib, sys
from pathlib import Path
info, entitlements = map(Path, sys.argv[1:])
key = os.environ["MITHKA_SPARKLE_PUBLIC_KEY"]
if len(base64.b64decode(key, validate=True)) != 32:
    raise SystemExit("Invalid Sparkle public key")
data = plistlib.loads(info.read_bytes())
data.update(SUPublicEDKey=key, SUEnableAutomaticChecks=False,
            SUEnableInstallerLauncherService=True, SUVerifyUpdateBeforeExtraction=True,
            SURequireSignedFeed=True, SURequireFeedBundleIdentifier=True,
            SUSignedFeedFailureExpirationInterval=0, SUAllowsKeyRotationBeforeExtraction=False,
            SUAllowsPackageUpdates=False)
info.write_bytes(plistlib.dumps(data))
caps = plistlib.loads(Path("macos/Runner/Release.entitlements").read_bytes())
caps["com.apple.security.temporary-exception.mach-lookup.global-name"] = [
    data["CFBundleIdentifier"] + suffix for suffix in ("-spks", "-spki")
]
entitlements.write_bytes(plistlib.dumps(caps))
PY
    codesign -f -s - --entitlements "$tools/zip.entitlements" "$app"
    codesign --verify --deep --strict "$app"
    ;;
  sign)
    # Read the secret through stdin. Neither a private key file nor a
    # command-line argument is needed in CI.
    key="${MITHKA_SPARKLE_PRIVATE_KEY:?}"
    unset MITHKA_SPARKLE_PRIVATE_KEY
    sign() { printf '%s' "$key" | "$tools/bin/sign_update" --ed-key-file - "$@"; }
    for label in arm64 x64; do
      archive="dist/mithka-${ARTIFACT_LABEL:?}-macos-$label.zip"
      feed="${archive%.zip}.xml"
      info="thin/$label/Mithka.app/Contents/Info.plist"
      signature="$(sign -p "$archive")"
      # Verify the signature against the exact public key embedded in the app.
      xcrun swift macos/ZipUpdater/Verify.swift "$info" "$archive" "$signature"
      python3 - "$info" "$archive" "$signature" > "$feed" <<'PY'
import os, plistlib, re, sys
from pathlib import Path
info = plistlib.loads(Path(sys.argv[1]).read_bytes())
archive = Path(sys.argv[2])
tag = os.environ["RELEASE_TAG"]
version, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]
if not re.fullmatch(r"\d+\.\d+\.\d+", version) or not build.isdigit():
    raise SystemExit("Invalid macOS bundle version")
if not re.fullmatch("v" + re.escape(version) + r"(-nightly\.\d{8}\.[a-f0-9]{7})?", tag):
    raise SystemExit("macOS version differs from the release tag")
if not re.fullmatch(r"mithka-[a-z0-9.-]+-macos-(arm64|x64)\.zip", archive.name):
    raise SystemExit("Invalid macOS asset name")
print(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel><title>Mithka</title>
<sparkle:bundleIdentifier>ad.neko.mithka</sparkle:bundleIdentifier>
<item><title>Mithka {version}</title>
<sparkle:version>{build}</sparkle:version>
<sparkle:shortVersionString>{version}</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion>
<enclosure url="https://github.com/iebb/mithka/releases/download/{tag}/{archive.name}"
 length="{archive.stat().st_size}" type="application/octet-stream" sparkle:edSignature="{sys.argv[3]}"/>
</item></channel></rss>""")
PY
      sign "$feed"
      sign --verify "$feed"
    done
    ;;
  *) echo 'expected fetch, embed or sign' >&2; exit 2 ;;
esac
