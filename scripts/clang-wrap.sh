#!/usr/bin/env bash
# BLOOD_CC wrapper for cross-compiling Blood to macos-x64 from Linux.
#
# Environment (set by build-in-docker.sh):
#   BLOOD_SDK_PATH             macOS SDK directory mounted in the container
#   BLOOD_SHIM_OBJ             compiled macOS 13 compatibility shim object (added at link)
#   BLOOD_REAL_CLANG           real clang binary (default: /usr/bin/clang-20)
#   BLOOD_DEPLOY_TARGET        triple used to rewrite Apple target flags
#                              (default: x86_64-apple-macosx13.0)
#   BLOOD_STRICT_AVAILABILITY  set to 1 to keep availability warnings-as-errors
#
# The wrapper:
#   1. Answers compiler probes (--version, -dumpmachine, --print-*, -###) untouched.
#   2. Rewrites any x86_64 Apple target flag to BLOOD_DEPLOY_TARGET so clang emits
#      availability checks/weak imports for the older deployment target.
#   3. Adds -isysroot on every compile/link call. `-fuse-ld=lld` and the shim
#      object are added ONLY on link calls (invocations with an @response file),
#      because -Werror rejects unused flags during compilation.
#   4. Disables unguarded-availability-new diagnostics by default; newer SDKs
#      contain APIs newer than macOS 13. Set BLOOD_STRICT_AVAILABILITY=1 to keep
#      the compiler's -Werror behaviour.
set -euo pipefail

real_clang="${BLOOD_REAL_CLANG:-/usr/bin/clang-20}"

# Answer compiler probes without injecting Apple-only flags.
case "${1-}" in
    --version|-dumpmachine|--print-*|-###)
        exec "$real_clang" "$@"
        ;;
esac

target="${BLOOD_DEPLOY_TARGET:-x86_64-apple-macosx13.0}"
: "${BLOOD_SDK_PATH:?BLOOD_SDK_PATH must point at the staged macOS SDK}"

args=()
prev_target=""
for arg in "$@"; do
    if [[ -n "$prev_target" ]]; then
        arg="$target"
        prev_target=""
    elif [[ "$arg" == "-target" || "$arg" == "--target" ]]; then
        prev_target="$arg"
    elif [[ "$arg" == --target=*-apple-* || "$arg" == --target=x86_64-apple-* ]]; then
        arg="--target=$target"
    elif [[ "$arg" == -target=*-apple-* || "$arg" == -target=x86_64-apple-* ]]; then
        arg="-target=$target"
    fi
    args+=("$arg")
done

is_link=0
for arg in "${args[@]}"; do
    case "$arg" in
        @*) is_link=1 ;;
    esac
done

extra_flags=(-isysroot "$BLOOD_SDK_PATH")
if [[ "$is_link" == 1 ]]; then
    extra_flags+=(-fuse-ld=lld)
    if [[ -n "${BLOOD_SHIM_OBJ:-}" ]]; then
        extra_flags+=("$BLOOD_SHIM_OBJ")
    fi
else
    if [[ "${BLOOD_STRICT_AVAILABILITY:-0}" != 1 ]]; then
        # Insert before the "--" separator some Blood compile commands emit.
        fixed=()
        inserted=0
        for arg in "${args[@]}"; do
            if [[ "$arg" == "--" && "$inserted" == 0 ]]; then
                fixed+=(-Wno-error=unguarded-availability-new -Wno-unguarded-availability-new)
                inserted=1
            fi
            fixed+=("$arg")
        done
        if [[ "$inserted" == 0 ]]; then
            fixed+=(-Wno-error=unguarded-availability-new -Wno-unguarded-availability-new)
        fi
        args=("${fixed[@]}")
    fi
fi

exec "$real_clang" "${extra_flags[@]}" "${args[@]}"
