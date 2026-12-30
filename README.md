# Blood on Intel Macs (macOS 13 / x86_64)

Build Blood programs as native **Intel Mac** binaries on a Mac that Blood itself no longer targets.

Blood ships prebuilt toolchains for macOS arm64 (macOS 15+), Linux x86-64/arm64, and Windows
x86-64. There is **no macOS Intel (x86_64) host toolchain**, and the `macos-x64` target is
cross-compile-only with a 15.0 deployment floor. This repository documents and automates
cross-compiling a Blood program in a Linux Docker container (used only as the build host) into a
`x86_64` Mach-O executable that runs natively on macOS 13 Ventura.

## Tested on

- Runtime / target machine: Intel MacBook Pro (Kaby Lake i7-7700HQ), macOS 13.7.8 (x86_64), 16 GB RAM
- Build host: Ubuntu 24.04 container, Clang 18.1.3, `ld64.lld`
- Blood: `0.0.26` (`linux-x86_64` release seed)
- SDK: `MacOSX13.3.sdk` from the Xcode Command Line Tools
- Result: Mach-O 64-bit executable `x86_64`, `minos 13.0`, ad-hoc signed, runs natively

## Quick start

Prerequisites on the Intel Mac:

- Docker Desktop or Docker Engine with a working `docker` CLI
- Xcode Command Line Tools (provides `xcrun` and the macOS SDK)
- `python3` (for the Mach-O patch script)

```sh
# Build the bundled example
./scripts/build-in-docker.sh examples/hello build/hello

# Run it natively on the Intel Mac
./build/hello

# Build any Blood project (directory containing package.blood)
./scripts/build-in-docker.sh /path/to/blood-project build/my-tool
```

`build-in-docker.sh` accepts an optional third argument: the entry symbol/package, e.g.
`myapp.main`.

## How it works

1. **Linux container as the Blood host.** A `ubuntu:24.04` image installs `clang`, `lld`, and the
   Blood `0.0.26` `linux-x86_64` seed compiler is downloaded (SHA-256 verified) into the build
   directory. Docker is used *only* to run the Blood compiler and linker; the output is a native
   Mach-O binary.
2. **Clang wrapper.** `BLOOD_CC` points at `scripts/clang-wrap.sh`, which prepends
   `-isysroot <macOS SDK> -fuse-ld=lld` and adds the compatibility shim object when linking.
   `BLOOD_DIRECT_LD=0` forces the clang driver instead of Blood's direct-linker probe.
3. **macOS 13 compatibility shim.** Blood's standard library and compiler runtime call Apple's
   `os_sync_wait_on_address`, `os_sync_wait_on_address_with_timeout`,
   `os_sync_wake_by_address_any`, and `os_sync_wake_by_address_all` APIs, which were introduced in
   macOS 14.4. `shim/macos13_shim.c` implements those four symbols on top of macOS 13's
   `__ulock_wait2` / `__ulock_wake`.
4. **Minimum OS patch.** Blood hard-codes a 15.0 deployment target when emitting Mach-O.
   `scripts/patch-macos-minos.py` rewrites the `LC_BUILD_VERSION` (and `LC_VERSION_MIN_MACOSX` if
   present) load commands to `minos 13.0` / `sdk 13.3` after linking.
5. **Codesign.** Blood invokes `/usr/bin/codesign` at the end of linking, so the build image
   provides a no-op `/usr/bin/codesign`. The real ad-hoc signature is applied on the Mac with
   `codesign --force --sign -` by the build script.

## Repository layout

```
scripts/build-in-docker.sh      orchestrates SDK staging, toolchain download, build, patch, sign
scripts/clang-wrap.sh           BLOOD_CC wrapper (sysroot, ld64.lld, shim object)
scripts/patch-macos-minos.py    rewrites Mach-O LC_BUILD_VERSION minos/sdk
shim/macos13_shim.c             os_sync_* compatibility shim for macOS 13
docker/Dockerfile               Ubuntu 24.04 build image with clang/lld and no-op codesign
examples/hello/                 minimal Blood program for smoke testing
PLAN.md                         improvement roadmap
AGENTS.md / .agent              instructions for AI agents working in this repo
```

## Caveats

- This is an **unofficial** workaround. The `macos-x64` target is marked cross-compile-only and
  has no CI upstream; behavior outside tested paths may differ.
- The shim covers only the four `os_sync_*` wait/wake symbols. Anything that calls a different
  macOS 14.4+ API would need another shim.
- x86-64 code is built for `x86-64-v3` (AVX2): Intel Haswell / AMD Zen or newer.
- The resulting binary is thin `x86_64` only (no arm64 slice / universal binary).

See `PLAN.md` for known gaps and ideas for improving the tooling.
