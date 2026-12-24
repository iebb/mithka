#!/usr/bin/env bash
# Build the desktop call engine with Mithka's patches, which remote assistance
# needs, and install it into native-libs/ntgcalls.
#
# Usage: scripts/build-ntgcalls.sh [work-directory]
#
# Verified on macOS (Apple silicon), Linux arm64 and Linux x64. Linux builds in
# upstream's container image, so it needs podman. Windows x64 needs Git Bash,
# Visual Studio 2022, Ninja and a short work directory: WebRTC's own paths take
# more than 200 of the 260 characters Windows allows.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PATCHES="$REPO_ROOT/packages/mithka_call/patches"
WORK="${1:-$(mktemp -d)}"
mkdir -p "$WORK"
WORK="$(cd "$WORK" && pwd)"

PYTHON="$(command -v python3 || command -v python)"
# print() would end the line with a carriage return on Windows, and Bash keeps it.
manifest() { "$PYTHON" -c "import json,sys;sys.stdout.write(json.load(open(sys.argv[1]))[sys.argv[2]])" "$SCRIPT_DIR/ntgcalls-manifest.json" "$1"; }

case "$(uname -s)" in
  Darwin) platform=macos; library=libntgcalls.dylib ;;
  Linux) platform=linux; library=libntgcalls.so ;;
  MINGW*|MSYS*|CYGWIN*) platform=windows; library=ntgcalls.dll ;;
  *) echo "error: unsupported system: $(uname -s)" >&2; exit 2 ;;
esac
machine="$(uname -m)"
run=()
if [[ "$platform" == macos ]]; then
  if [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" != 1 ]]; then
    echo "error: the engine only builds on Apple silicon Macs" >&2
    exit 2
  fi
  # A shell under Rosetta would otherwise configure an x86_64 build.
  machine=arm64
  run=(arch -arm64)
fi
if [[ "$platform" == windows ]]; then
  # Without this CMake writes a Visual Studio project, which ignores the
  # toolchain's compiler and puts the library elsewhere.
  export CMAKE_GENERATOR=Ninja
  # C:/... instead of /c/..., which CMake does not know.
  WORK="$(cygpath -m "$WORK")"
  PYTHON="$(cygpath -m "$PYTHON")"
fi
case "$machine" in
  arm64|aarch64) architecture=arm64 ;;
  x86_64|amd64) architecture=x64 ;;
  *) echo "error: unsupported architecture: $machine" >&2; exit 2 ;;
esac

source_dir="$WORK/ntgcalls"
build_python="$PYTHON"
if [[ "$platform" == linux ]]; then
  # The engine needs a newer Clang than distributions carry, and Chromium's
  # prebuilt one does not exist for Linux arm64. Upstream's image has it, and its
  # old glibc keeps the library loadable on systems older than this one.
  command -v podman >/dev/null || {
    echo "error: building the engine on Linux needs podman" >&2
    exit 2
  }
  run=(podman run --rm --volume "$source_dir:$source_dir" --workdir "$source_dir"
    "$(manifest "build_image_linux_$architecture")")
  build_python=python3
fi
if [[ ! -d "$source_dir/.git" ]]; then
  git clone --quiet --depth 1 --branch "$(manifest release_tag)" \
    "https://github.com/$(manifest repository).git" "$source_dir"
fi
if [[ "$(git -C "$source_dir" rev-parse HEAD)" != "$(manifest commit)" ]]; then
  echo "error: the release tag no longer points at the pinned commit" >&2
  exit 1
fi
git -C "$source_dir" checkout --quiet --force HEAD
git -C "$source_dir" submodule update --quiet --init --depth 1
for patch in "$PATCHES"/*.patch; do
  git -C "$source_dir" apply "$patch"
done

cd "$source_dir"
# The toolchain runs this Python to pick its compiler; it fails with "No Clang
# build found" when the path is missing.
${run[@]+"${run[@]}"} cmake -P cmake/ThirdPartyNotices.cmake
${run[@]+"${run[@]}"} cmake -S . -B build_shared \
  -DCMAKE_BUILD_TYPE=Release -DSTATIC_BUILD=OFF -DBINDING=c \
  -DPython_EXECUTABLE="$build_python" \
  -DCMAKE_TOOLCHAIN_FILE="$source_dir/cmake/Toolchain.cmake"
${run[@]+"${run[@]}"} cmake --build build_shared --config Release --parallel

built="$source_dir/shared-output/lib/$library"
grep -q ntg_send_data_message "$built" || {
  echo "error: the built engine lacks the data-message functions" >&2
  exit 1
}
destination="$REPO_ROOT/native-libs/ntgcalls/$platform-$architecture"
mkdir -p "$destination"
install -m 0755 "$built" "$destination/$library"
echo "Installed patched call engine: $destination/$library"
