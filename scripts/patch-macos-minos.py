#!/usr/bin/env python3
"""Rewrite Mach-O minimum macOS / SDK versions.

Blood always links macOS output with LC_BUILD_VERSION minos=15.0. For an Intel Mac
running macOS 13, patch the load command down to the requested deployment version.

Usage:
    patch-macos-minos.py <macho-binary> [--min-os 13.0] [--sdk 13.3]
"""

import argparse
import struct
import sys

MH_MAGIC_64 = 0xFEEDFACF
LC_VERSION_MIN_MACOSX = 0x24
LC_BUILD_VERSION = 0x32
PLATFORM_MACOS = 1


def pack_version(text: str) -> int:
    parts = text.split(".")
    if not 1 <= len(parts) <= 3:
        raise ValueError(f"invalid version: {text!r}")
    nums = [int(p) for p in parts] + [0] * (3 - len(parts))
    major, minor, patch = nums
    if not (0 <= major <= 0xFFFF and 0 <= minor <= 0xFF and 0 <= patch <= 0xFF):
        raise ValueError(f"version out of range: {text!r}")
    return (major << 16) | (minor << 8) | patch


def unpack_version(value: int) -> str:
    return f"{(value >> 16) & 0xFFFF}.{(value >> 8) & 0xFF}.{value & 0xFF}"


def patch(path: str, min_os: int, sdk: int) -> int:
    with open(path, "rb") as fh:
        data = bytearray(fh.read())

    if len(data) < 32:
        raise ValueError("file too small to be a Mach-O binary")

    magic = struct.unpack_from("<I", data, 0)[0]
    if magic != MH_MAGIC_64:
        if magic == 0xCAFEBABE or magic == 0xBEBAFECA:
            raise ValueError("universal (fat) Mach-O binaries are not supported")
        raise ValueError(f"not a 64-bit little-endian Mach-O binary (magic={magic:#x})")

    ncmds = struct.unpack_from("<I", data, 16)[0]
    offset = 32
    found = 0

    for _ in range(ncmds):
        if offset + 8 > len(data):
            raise ValueError("truncated load command table")
        cmd, cmdsize = struct.unpack_from("<II", data, offset)
        if cmdsize < 8 or offset + cmdsize > len(data):
            raise ValueError("invalid load command size")

        if cmd == LC_BUILD_VERSION:
            platform, old_min, old_sdk, ntools = struct.unpack_from("<IIII", data, offset + 8)
            if platform == PLATFORM_MACOS:
                struct.pack_into("<I", data, offset + 12, min_os)
                struct.pack_into("<I", data, offset + 16, sdk)
                print(
                    f"LC_BUILD_VERSION: minos {unpack_version(old_min)} -> {unpack_version(min_os)}, "
                    f"sdk {unpack_version(old_sdk)} -> {unpack_version(sdk)}"
                )
                found += 1
        elif cmd == LC_VERSION_MIN_MACOSX:
            old_ver, old_sdk = struct.unpack_from("<II", data, offset + 8)
            struct.pack_into("<I", data, offset + 8, min_os)
            struct.pack_into("<I", data, offset + 12, sdk)
            print(
                f"LC_VERSION_MIN_MACOSX: version {unpack_version(old_ver)} -> {unpack_version(min_os)}, "
                f"sdk {unpack_version(old_sdk)} -> {unpack_version(sdk)}"
            )
            found += 1

        offset += cmdsize

    if found == 0:
        raise ValueError("no macOS build-version load command found")

    with open(path, "wb") as fh:
        fh.write(data)
    return found


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", help="Mach-O x86_64 executable to patch in place")
    parser.add_argument("--min-os", default="13.0", help="minimum macOS version (default: 13.0)")
    parser.add_argument("--sdk", default="13.3", help="SDK version to record (default: 13.3)")
    args = parser.parse_args()

    try:
        patch(args.binary, pack_version(args.min_os), pack_version(args.sdk))
    except (OSError, ValueError, struct.error) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
