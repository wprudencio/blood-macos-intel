#!/usr/bin/env bash
# BLOOD_CC wrapper for cross-compiling Blood to macos-x64 from Linux.
#
# Environment (set by build-in-docker.sh):
#   BLOOD_SDK_PATH      macOS SDK directory mounted in the container
#   BLOOD_SHIM_OBJ      compiled macOS 13 compatibility shim object (added at link)
#   BLOOD_REAL_CLANG    actual clang binary (default: /usr/bin/clang-18)
set -euo pipefail

real_clang="${BLOOD_REAL_CLANG:-/usr/bin/clang-18}"

# Answer compiler probes without injecting Apple-only flags.
case "${1-}" in
    --version|-dumpmachine|--print-*|-###)
        exec "$real_clang" "$@"
        ;;
esac

: "${BLOOD_SDK_PATH:?BLOOD_SDK_PATH must point at the staged macOS SDK}"
extra_flags=(-isysroot "$BLOOD_SDK_PATH" -fuse-ld=lld)

# Linking goes through a response file (@...): include the compatibility shim.
is_link=0
for arg in "$@"; do
    case "$arg" in
        @*) is_link=1 ;;
    esac
done
if [[ "$is_link" == 1 && -n "${BLOOD_SHIM_OBJ:-}" ]]; then
    extra_flags+=("$BLOOD_SHIM_OBJ")
fi

exec "$real_clang" "${extra_flags[@]}" "$@"
