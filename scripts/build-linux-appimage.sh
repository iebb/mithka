#!/usr/bin/env bash
set -euo pipefail

repository_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
architecture="${1:?usage: build-linux-appimage.sh <x64|arm64> <bundle> <output.AppImage>}"
bundle="$(realpath "${2:?missing Flutter bundle}")"
output="$(realpath -m "${3:?missing output AppImage path}")"
case "$architecture" in
  x64)
    appimage_arch=x86_64
    expected_machine=62
    tool_digest=c20cd71e3a4e3b80c3483cef793cda3f4e990aca14014d23c544ca3ce1270b4d
    ;;
  arm64)
    appimage_arch=aarch64
    expected_machine=183
    tool_digest=620095110d693282b8ebeb244a95b5e911cf8f65f76c88b4b47d16ae6346fcff
    ;;
  *) echo "Unsupported Linux architecture: $architecture" >&2; exit 1 ;;
esac

# Reject missing or mixed-architecture bundles before downloading tools.
python3 - "$bundle" "$expected_machine" <<'PY'
import pathlib
import struct
import sys

bundle = pathlib.Path(sys.argv[1])
for name in ('mithka', 'lib/libflutter_linux_gtk.so', 'lib/libapp.so', 'lib/libtdjson.so'):
    with (bundle / name).open('rb') as binary:
        header = binary.read(20)
    if (len(header) != 20 or header[:6] != b'\x7fELF\x02\x01'
            or struct.unpack_from('<H', header, 18)[0] != int(sys.argv[2])):
        raise SystemExit(f'Wrong ELF architecture: {name}')
if not (bundle / 'data/flutter_assets').is_dir():
    raise SystemExit('Missing Flutter assets')
PY

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
appdir="$work/Mithka.AppDir"
mkdir -p "$appdir/usr/bin" "$(dirname -- "$output")"
cp -a "$bundle/." "$appdir/usr/bin/"
# Flutter resolves data and lib relative to its executable. Keep that layout
# while allowing linuxdeploy to collect plugin and dlopen dependencies in lib.
mv "$appdir/usr/bin/lib" "$appdir/usr/lib"
ln -s ../lib "$appdir/usr/bin/lib"
# Drop unused plugins (including package:jni's libjvm-linked library) and
# strip symbols before linuxdeploy follows their dependencies.
python3 "$repository_root/scripts/prune-desktop-bundle.py" linux "$appdir/usr/bin"
"$repository_root/scripts/check-linux-no-system-ffmpeg.sh" "$appdir"
install -m 0644 \
  "$repository_root/macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_512.png" \
  "$work/ad.neko.mithka.png"

tool="$work/linuxdeploy-$appimage_arch.AppImage"
curl --fail --location --retry 3 \
  "https://github.com/linuxdeploy/linuxdeploy/releases/download/1-alpha-20251107-1/linuxdeploy-$appimage_arch.AppImage" \
  --output "$tool"
printf '%s  %s\n' "$tool_digest" "$tool" | sha256sum --check --status
curl --fail --location --retry 3 \
  'https://raw.githubusercontent.com/linuxdeploy/linuxdeploy-plugin-gtk/7a3fbc31a9e5075073ff8790f26effbac5f84453/linuxdeploy-plugin-gtk.sh' \
  --output "$work/linuxdeploy-plugin-gtk.sh"
printf '%s  %s\n' \
  b0f4cbc684a0103a9651f0955b635eaea0096b3a66c0f5a2c2aa337960375171 \
  "$work/linuxdeploy-plugin-gtk.sh" | sha256sum --check --status
chmod 0755 "$tool" "$work/linuxdeploy-plugin-gtk.sh"

# Explicit --library arguments also collect the dependencies of libraries
# loaded through Dart FFI, which ldd on the launcher alone cannot see.
libraries=()
while IFS= read -r -d '' library; do
  libraries+=(--library "$library")
done < <(find "$appdir/usr/lib" -type f -name '*.so*' -print0)
version="$(sed -nE 's/^version: +([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' "$repository_root/pubspec.yaml")"
test -n "$version"
desktop="$work/ad.neko.mithka.desktop"
cp "$repository_root/linux/appimage/ad.neko.mithka.desktop" "$desktop"
update_repository="${MITHKA_UPDATE_REPOSITORY:-iebb/mithka}"
if [[ ! "$update_repository" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$ ]]; then
  echo "Expected MITHKA_UPDATE_REPOSITORY in owner/repo format" >&2
  exit 1
fi
cat >> "$desktop" <<EOF
X-AppImage-Homepage=https://github.com/iebb/mithka
X-AppImage-Name=Mithka
X-AppImage-Version=$version
X-AppImage-Arch=$appimage_arch
X-AppImage-UpdateURL=https://github.com/$update_repository
EOF
export LDAI_UPDATE_INFORMATION="gh-releases-zsync|${update_repository%/*}|${update_repository#*/}|latest|mithka-*-linux-$architecture.AppImage.zsync"
export ARCH="$appimage_arch" LDAI_OUTPUT="$output" APPIMAGE_EXTRACT_AND_RUN=1
export DEPLOY_GTK_VERSION=3
# Some FFI libraries have no peer-library
# RUNPATH. Resolve those from the bundle while linuxdeploy scans dependencies.
export LD_LIBRARY_PATH="$appdir/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
# appimagetool passes an absolute image path to zsyncmake, which writes
# <basename>.zsync in its working directory. Keep the pair together.
(
  cd "$(dirname -- "$output")"
  "$tool" --appdir "$appdir" --executable "$appdir/usr/bin/mithka" \
    "${libraries[@]}" --plugin gtk \
    --desktop-file "$desktop" \
    --icon-file "$work/ad.neko.mithka.png" \
    --custom-apprun "$repository_root/linux/appimage/AppRun" --output appimage
)
test -s "$output" || { echo "Missing AppImage: $output" >&2; exit 1; }
unset APPIMAGE_EXTRACT_AND_RUN
chmod 0755 "$output"
test -s "$output.zsync" || { echo "Missing zsync metadata: $output.zsync" >&2; exit 1; }
test "$("$output" --appimage-updateinformation)" = "$LDAI_UPDATE_INFORMATION" || {
  echo 'AppImage update information does not match its architecture' >&2
  exit 1
}
grep -aFxq "Filename: $(basename "$output")" "$output.zsync" || {
  echo 'zsync metadata names a different AppImage' >&2
  exit 1
}
if find "$appdir" -name 'libjvm.so*' -print | grep -q .; then
  echo 'The AppImage must not bundle a JVM; package:jni is Android-only' >&2
  exit 1
fi

# linuxdeploy copies whatever the bundle links, so check its output as well.
"$repository_root/scripts/check-linux-no-system-ffmpeg.sh" "$appdir"

# Exercise the produced runtime without requiring FUSE on the CI runner.
mkdir "$work/check"
(cd "$work/check" && "$output" --appimage-extract >/dev/null)
test -x "$work/check/squashfs-root/AppRun"
test -x "$work/check/squashfs-root/usr/bin/mithka"
test -f "$work/check/squashfs-root/usr/bin/lib/libtdjson.so"
test -d "$work/check/squashfs-root/usr/bin/data/flutter_assets"
while IFS= read -r field; do
  grep -Fxq "$field" "$work/check/squashfs-root/ad.neko.mithka.desktop"
done < <(grep '^X-AppImage-' "$desktop")
echo "AppImage created and extracted successfully: $output"
