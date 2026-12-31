#!/usr/bin/env bash
# Download and unpack a macOS SDK for cross-compiling newer Blood projects on a
# Mac whose Xcode Command Line Tools ship an older SDK (e.g. MacOSX13.3.sdk).
#
# Usage:
#   scripts/fetch-macos-sdk.sh [VERSION] [OUTPUT_DIR]
#
#   VERSION     defaults to 15.0
#   OUTPUT_DIR  defaults to <repo>/build/sdk-download; prints the SDK path
#
# SDK archives are fetched from the community mirror:
#   https://github.com/joseluisq/macosx-sdks/releases
# Only use an SDK you are entitled to use under Apple's license terms; this
# mirror is unofficial. If `xcrun --show-sdk-path` already points at a new
# enough SDK, set BLOOD_SDK_SRC to it instead of using this script.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-15.0}"
OUTDIR="${2:-$ROOT/build/sdk-download}"
SDK_NAME="MacOSX${VERSION}.sdk"
URL="https://github.com/joseluisq/macosx-sdks/releases/download/${VERSION}/${SDK_NAME}.tar.xz"

mkdir -p "$OUTDIR"
SDK_PATH="$OUTDIR/$SDK_NAME"
if [[ -d "$SDK_PATH/usr/include" ]]; then
    echo "SDK already present: $SDK_PATH"
    echo "$SDK_PATH"
    exit 0
fi

tmp="$(mktemp "$OUTDIR/.${SDK_NAME}.XXXXXX.tar.xz")"
trap 'rm -f "$tmp"' EXIT
echo "==> downloading $SDK_NAME" >&2
curl -fsSL --retry 3 -o "$tmp" "$URL"
echo "==> extracting into $OUTDIR" >&2
tar xJf "$tmp" -C "$OUTDIR"
chmod -R u+w "$SDK_PATH" 2>/dev/null || true
[[ -d "$SDK_PATH/usr/include" ]] || { echo "error: extraction did not create $SDK_PATH" >&2; exit 1; }
echo "$SDK_PATH"
