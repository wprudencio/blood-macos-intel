#!/usr/bin/env bash
# Cross-compile a Blood project into a native Intel macOS (x86_64) binary.
#
# Docker is used only as the Linux build host; the output runs natively on macOS.
#
# Usage:
#   scripts/build-in-docker.sh <blood-project-dir> <output-binary> [entry]
#
# Environment overrides:
#   BLOOD_VERSION       Blood release version (default: 0.0.26)
#   BLOOD_SEED_SHA256   expected sha256 of the Linux x86_64 seed tarball
#                       (defaults to the known 0.0.26 checksum)
#   BLOOD_BUILD_DIR     scratch/cache directory (default: <repo>/build)
#   BLOOD_DOCKER_IMAGE  Docker image tag (default: blood-macos-x64-builder)
#   BLOOD_SDK_SRC       macOS SDK directory (default: xcrun --sdk macosx --show-sdk-path)
#   BLOOD_MIN_MACOS     deployment target/minos (default: 13.0)
#   BLOOD_SDK_VERSION   SDK version written by the Mach-O patch script (default: 13.3)
#   BLOOD_JOBS          compiler jobs inside the container (default: 2; raise with more RAM)
#   BLOOD_CPU           optional BLOOD_CPU value passed to the Blood compiler
#   BLOOD_STRICT_AVAILABILITY  set 1 to keep unguarded-availability-new errors
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

BLOOD_VERSION="${BLOOD_VERSION:-0.0.26}"
if [[ -z "${BLOOD_SEED_SHA256+x}" ]]; then
    if [[ "$BLOOD_VERSION" == "0.0.26" ]]; then
        BLOOD_SEED_SHA256="48d8559540831112ae35d5699db990eec5176566eee8e3ac29505fd34e62c1e6"
    else
        BLOOD_SEED_SHA256=""
    fi
fi
BUILD_DIR="${BLOOD_BUILD_DIR:-$ROOT/build}"
IMAGE="${BLOOD_DOCKER_IMAGE:-blood-macos-x64-builder}"
MIN_OS="${BLOOD_MIN_MACOS:-13.0}"
SDK_VERSION="${BLOOD_SDK_VERSION:-13.3}"
JOBS="${BLOOD_JOBS:-2}"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

if [[ $# -lt 2 || $# -gt 3 ]]; then
    echo "usage: $0 <blood-project-dir> <output-binary> [entry]" >&2
    exit 2
fi

[[ -d "$1" ]] || die "project directory not found: $1"
PROJECT="$(cd "$1" && pwd)"
[[ -f "$PROJECT/package.blood" || -f "$PROJECT/workspace.blood" ]] ||
    die "no package.blood/workspace.blood in $PROJECT"
OUTPUT="$2"
ENTRY="${3:-}"
OUT_NAME="$(basename "$OUTPUT")"

command -v docker >/dev/null 2>&1 || die "docker CLI not found"
docker info >/dev/null 2>&1 || die "Docker daemon is not running"
command -v python3 >/dev/null 2>&1 || die "python3 not found"
command -v shasum >/dev/null 2>&1 || die "shasum not found"
command -v codesign >/dev/null 2>&1 || die "codesign not found (Xcode Command Line Tools required)"

# --- macOS SDK ---------------------------------------------------------------
SDK_SRC="${BLOOD_SDK_SRC:-}"
if [[ -z "$SDK_SRC" ]]; then
    SDK_SRC="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
fi
[[ -n "$SDK_SRC" && -d "$SDK_SRC" ]] ||
    die "macOS SDK not found; install Xcode Command Line Tools, run scripts/fetch-macos-sdk.sh, or set BLOOD_SDK_SRC"
SDK_SRC="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$SDK_SRC")"

mkdir -p "$BUILD_DIR" "$BUILD_DIR/toolchain" "$BUILD_DIR/cache" "$BUILD_DIR/out"

if [[ ! -d "$BUILD_DIR/sdk" ]]; then
    echo "==> staging macOS SDK from $SDK_SRC"
    cp -R "$SDK_SRC" "$BUILD_DIR/sdk"
    chmod -R u+w "$BUILD_DIR/sdk"
fi

# --- Blood Linux seed toolchain ---------------------------------------------
if [[ ! -x "$BUILD_DIR/toolchain/blood" ]]; then
    tarball="$BUILD_DIR/blood-${BLOOD_VERSION}-linux-x86_64.tar.gz"
    if [[ ! -f "$tarball" ]]; then
        url="https://github.com/anomalyco/blood/releases/download/v${BLOOD_VERSION}/blood-${BLOOD_VERSION}-linux-x86_64.tar.gz"
        echo "==> downloading Blood $BLOOD_VERSION seed (linux-x86_64)"
        curl -fsSL --retry 3 -o "$tarball" "$url"
    fi
    if [[ -n "$BLOOD_SEED_SHA256" ]]; then
        actual="$(shasum -a 256 "$tarball" | awk '{print $1}')"
        [[ "$actual" == "$BLOOD_SEED_SHA256" ]] ||
            die "seed checksum mismatch: got $actual, expected $BLOOD_SEED_SHA256"
    else
        echo "==> warning: BLOOD_SEED_SHA256 is empty; skipping seed checksum verification"
    fi
    tar xzf "$tarball" -C "$BUILD_DIR/toolchain"
fi
[[ -x "$BUILD_DIR/toolchain/blood" ]] || die "Blood seed did not unpack into $BUILD_DIR/toolchain"

# --- Build helpers ------------------------------------------------------------
cp "$ROOT/shim/macos13_shim.c" "$BUILD_DIR/macos13_shim.c"
cp "$ROOT/scripts/clang-wrap.sh" "$BUILD_DIR/clang-wrap"
chmod +x "$BUILD_DIR/clang-wrap"

if ! docker image inspect "$IMAGE" >/dev/null 2>&1 ||
   ! docker run --rm "$IMAGE" test -x /usr/bin/clang-20 >/dev/null 2>&1; then
    echo "==> building Docker image $IMAGE"
    docker build -t "$IMAGE" "$ROOT/docker"
fi

echo "==> compiling compatibility shim"
docker run --rm \
    -v "$BUILD_DIR:/work" -w /work \
    "$IMAGE" \
    clang-20 --target="x86_64-apple-macosx${MIN_OS}" \
        -isysroot /work/sdk -O2 \
        -c /work/macos13_shim.c -o /work/macos13_shim.o

# --- Build -------------------------------------------------------------------
echo "==> building Blood project for macos-x64: $PROJECT"
rm -f "$BUILD_DIR/out/$OUT_NAME"
docker_args=(
    --rm
    -v "$BUILD_DIR:/work"
    -v "$PROJECT:/work/project"
    -w /work/project
    -e HOME=/root
    -e BLOOD_CACHE_DIR=/work/cache
    -e BLOOD_CC=/work/clang-wrap
    # Put the SDK under /usr/local/include so Blood 0.0.25+'s external-package
    # confinement treats SDK headers as allowed system headers.
    -v "$BUILD_DIR/sdk:/usr/local/include/macsdk:ro"
    -e BLOOD_SDK_PATH=/usr/local/include/macsdk
    -e BLOOD_SHIM_OBJ=/work/macos13_shim.o
    -e BLOOD_DEPLOY_TARGET="x86_64-apple-macosx${MIN_OS}"
    -e BLOOD_JOBS="$JOBS"
    -e ENTRY="$ENTRY"
    -e OUT_NAME="$OUT_NAME"
)
if [[ -n "${BLOOD_CPU:-}" ]]; then
    docker_args+=(-e BLOOD_CPU="$BLOOD_CPU")
fi
if [[ "${BLOOD_STRICT_AVAILABILITY:-0}" == "1" ]]; then
    docker_args+=(-e BLOOD_STRICT_AVAILABILITY=1)
fi
docker run "${docker_args[@]}" "$IMAGE" bash -euc '
    if [[ -f package.lock || -f workspace.lock ]]; then
        /work/toolchain/blood pkg fetch
    fi
    if [[ -n "${ENTRY:-}" ]]; then
        /work/toolchain/blood build --target macos-x64 "$ENTRY" -o "/work/out/$OUT_NAME"
    else
        /work/toolchain/blood build --target macos-x64 -o "/work/out/$OUT_NAME"
    fi
'

[[ -f "$BUILD_DIR/out/$OUT_NAME" ]] || die "build did not produce $BUILD_DIR/out/$OUT_NAME"

# --- Patch minimum OS, sign, publish -----------------------------------------
echo "==> patching Mach-O deployment target to macOS ${MIN_OS} (sdk ${SDK_VERSION})"
python3 "$ROOT/scripts/patch-macos-minos.py" "$BUILD_DIR/out/$OUT_NAME" \
    --min-os "$MIN_OS" --sdk "$SDK_VERSION"

echo "==> ad-hoc signing"
codesign --force --sign - "$BUILD_DIR/out/$OUT_NAME"

mkdir -p "$(dirname "$OUTPUT")"
cp "$BUILD_DIR/out/$OUT_NAME" "$OUTPUT"
chmod +x "$OUTPUT"

echo "==> built: $OUTPUT"
file "$OUTPUT"
if command -v otool >/dev/null 2>&1; then
    otool -l "$OUTPUT" | grep -A4 LC_BUILD_VERSION || true
fi
