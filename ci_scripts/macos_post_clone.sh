#!/bin/sh
#
# Xcode Cloud post-clone setup for the native macOS Mithka target.
#
# Required secret workflow environment variables:
#   TELEGRAM_API_ID
#   TELEGRAM_API_HASH
#
# Optional secret workflow environment variables:
#   SENTRY_DSN
#
# Xcode Cloud performs signing and TestFlight distribution. This script only
# recreates deterministic build inputs that aren't committed to Git: Flutter,
# generated configuration, Telegram compile-time configuration, CocoaPods, and
# the pinned universal TDLib dylib.

set -eu

COCOAPODS_VERSION="1.17.0"

retry() {
  attempts="$1"
  delay="$2"
  shift 2
  attempt=1
  while :; do
    "$@" && return 0
    status=$?
    if [ "$attempt" -ge "$attempts" ]; then
      echo "error: command failed after $attempts attempts: $*" >&2
      return "$status"
    fi
    echo "warning: retrying command $((attempt + 1))/$attempts in ${delay}s" >&2
    sleep "$delay"
    attempt=$((attempt + 1))
    delay=$((delay * 2))
  done
}

ensure_cocoapods() {
  installed_version="$(pod --version 2>/dev/null || true)"
  if [ "$installed_version" != "$COCOAPODS_VERSION" ]; then
    echo "Installing CocoaPods $COCOAPODS_VERSION"
    retry 3 10 sudo gem install cocoapods -v "$COCOAPODS_VERSION" --no-document
    hash -r
    installed_version="$(pod --version 2>/dev/null || true)"
  fi
  if [ "$installed_version" != "$COCOAPODS_VERSION" ]; then
    echo "error: expected CocoaPods $COCOAPODS_VERSION, found ${installed_version:-missing}" >&2
    exit 1
  fi
  echo "Using CocoaPods $installed_version"
}

REPO="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$REPO"
FLUTTER_VERSION="$(plutil -extract flutter raw .fvmrc)"

if [ -n "${MITHKA_CI_PLATFORM:-}" ] && [ "$MITHKA_CI_PLATFORM" != "macos" ]; then
  echo "error: macOS setup invoked for platform $MITHKA_CI_PLATFORM" >&2
  exit 1
fi

RAW_VERSION="$(awk '/^version:/ { print $2; exit }' pubspec.yaml)"
SOURCE_VERSION="${RAW_VERSION%%+*}"
# Preserve the exact source/GitHub marketing version, including the patch, on
# every branch. iOS derives the same value; the macOS project reads it from the
# generated xcconfig via --build-name below.
APP_VERSION="$(sh "$REPO/scripts/apple_marketing_version.sh" \
  "$RAW_VERSION" "${CI_BRANCH:-${GITHUB_REF_NAME:-}}")"

# Xcode Cloud replaces distributed products' build number with its own
# monotonically increasing CI build number. Use the same value in the archive
# so diagnostics and generated metadata agree with the TestFlight build. Local
# invocations retain a collision-resistant timestamp fallback.
APP_BUILD_NUMBER="${CI_BUILD_NUMBER:-$(date -u '+%s')}"
GIT_COMMIT="${CI_COMMIT:-$(git rev-parse --short HEAD)}"
GIT_COMMIT="$(printf '%s' "$GIT_COMMIT" | cut -c1-7)"
echo "Preparing Mithka macOS ${APP_VERSION}+${APP_BUILD_NUMBER} (${GIT_COMMIT}, source: ${SOURCE_VERSION})"

if ! command -v flutter >/dev/null 2>&1; then
  echo "Installing Flutter $FLUTTER_VERSION"
  retry 3 10 git clone --depth 1 --branch "$FLUTTER_VERSION" \
    https://github.com/flutter/flutter.git "$HOME/flutter"
  export PATH="$HOME/flutter/bin:$PATH"
fi
flutter --version
ensure_cocoapods

: "${TELEGRAM_API_ID:?set TELEGRAM_API_ID as a secret Xcode Cloud environment variable}"
: "${TELEGRAM_API_HASH:?set TELEGRAM_API_HASH as a secret Xcode Cloud environment variable}"
python3 - <<'PY'
import json
import os
from pathlib import Path

api_id = os.environ["TELEGRAM_API_ID"]
if not api_id.isdigit() or int(api_id) <= 0:
    raise SystemExit("TELEGRAM_API_ID must be a positive integer")
api_hash = os.environ["TELEGRAM_API_HASH"]
if not api_hash:
    raise SystemExit("TELEGRAM_API_HASH must not be empty")
Path("lib/config").mkdir(parents=True, exist_ok=True)
Path("lib/config/secrets.dart").write_text(
    "class Secrets {\n"
    f"  static const int apiId = {api_id};\n"
    f"  static const String apiHash = {json.dumps(api_hash)};\n"
    "  static bool get isConfigured => apiId != 0 && apiHash.isNotEmpty;\n"
    "}\n"
)
PY

echo "Preparing manifest-pinned universal macOS TDLib"
"$REPO/scripts/build-tdjson-desktop.sh" macos native-libs/libtdjson.dylib

# The App Store build ships without the call engine: that library is Apple
# silicon only and needs macOS 14, below which this universal app still runs.
# App Review rejects capabilities an app does not use, so the camera goes too.
/usr/libexec/PlistBuddy -c 'Delete :com.apple.security.device.camera' \
  macos/Runner/Release.entitlements
/usr/libexec/PlistBuddy -c 'Delete :NSCameraUsageDescription' \
  macos/Runner/Info.plist

flutter config --enable-swift-package-manager
flutter precache --macos
flutter pub get

# This also downloads every Swift package. A damaged archive stays in Flutter's
# package directory, so clear it before the next attempt; pub get then restores
# the plugin copies that Flutter keeps beside the downloads.
configure_macos_build() {
  flutter build macos --release --config-only \
    --dart-define="I_DONT_FUCKING_CARE_ABOUT_TOS=false" \
    --build-name="$APP_VERSION" \
    --build-number="$APP_BUILD_NUMBER" \
    --dart-define="GIT_COMMIT=$GIT_COMMIT" \
    --dart-define="CI_BUILD_STAMP=$APP_BUILD_NUMBER" \
    --dart-define="SENTRY_DSN=${SENTRY_DSN:-}" && return 0
  configure_status=$?
  rm -rf build/macos/SourcePackages
  flutter pub get
  return "$configure_status"
}
retry 3 10 configure_macos_build

# Some Flutter plugins declare Resources in Package.swift without creating the
# directory. Xcode treats that as an invalid package manifest, which prevents
# locked dependency resolution in Xcode Cloud. Repair only generated packages
# that explicitly declare the directory.
ensure_declared_plugin_resources() {
  packages_root="macos/Flutter/ephemeral/Packages/.packages"
  declared_count=0

  for package_root in "$packages_root"/*; do
    package_manifest="$package_root/Package.swift"
    [ -f "$package_manifest" ] || continue
    grep -Fq '.process("Resources")' "$package_manifest" || continue
    target_count=0
    for target_root in "$package_root"/Sources/*; do
      [ -d "$target_root" ] || continue
      target_count=$((target_count + 1))
      mkdir -p "$target_root/Resources"
    done
    if [ "$target_count" -eq 0 ]; then
      echo "error: no generated targets found for $package_root" >&2
      exit 1
    fi
    declared_count=$((declared_count + 1))
  done

  if [ "$declared_count" -eq 0 ]; then
    echo "error: no generated plugin package declared Resources" >&2
    exit 1
  fi
}

ensure_declared_plugin_resources

# A small set of desktop plugins still uses CocoaPods while the remaining
# plugins use Flutter's generated Swift package. Recreate the checked-in lock's
# exact sandbox before Xcode Cloud invokes xcodebuild.
(
  cd macos
  retry 4 8 pod install --deployment
  diff -q Podfile.lock Pods/Manifest.lock
)

# The Xcode Cloud workflow deliberately disables automatic package resolution.
# Resolve the committed workspace lock after Flutter has generated its local
# plugin packages so the archive step receives a populated package cache.
echo "Resolving macOS Swift package dependencies"
XCODE_DERIVED_DATA_PATH="${CI_DERIVED_DATA_PATH:-$REPO/build/xcode-cloud-derived-data}"
mkdir -p "$XCODE_DERIVED_DATA_PATH"
retry 3 10 xcodebuild -resolvePackageDependencies \
  -workspace macos/Runner.xcworkspace \
  -scheme Runner \
  -onlyUsePackageVersionsFromResolvedFile \
  -derivedDataPath "$XCODE_DERIVED_DATA_PATH"

test -s macos/Flutter/ephemeral/Flutter-Generated.xcconfig
test -d macos/Runner.xcworkspace
test -s macos/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved
echo "macOS Xcode Cloud post-clone setup complete"
