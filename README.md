# Blood on Intel Macs (macOS 13 / x86_64)

Build Blood programs as native **Intel Mac** binaries on a Mac that Blood itself no longer targets.

Blood ships prebuilt toolchains for macOS arm64 (macOS 15+), Linux x86-64/arm64, and Windows
x86-64. There is **no macOS Intel (x86_64) host toolchain**, and the `macos-x64` target is
cross-compile-only with a 15.0 deployment floor. This repository documents and automates
cross-compiling Blood programs in a Linux Docker container (used only as the build host) into a
`x86_64` Mach-O executable that runs natively on macOS 13 Ventura.

## Tested environment

- Runtime / target machine: Intel MacBook Pro (Kaby Lake i7-7700HQ), macOS 13.7.8 (x86_64), 16 GB RAM
- Build host: Ubuntu 24.04 container, Clang 20.1.2, `lld-20` (`ld64.lld`)
- Blood toolchains used: `0.0.21` (patched), `0.0.23` (patched), `0.0.25`, `0.0.26`
- SDKs: local `MacOSX13.3.sdk` from the Xcode Command Line Tools, or `MacOSX15.0.sdk` fetched for
  projects whose sources need newer SDK headers/APIs
- Verified build types: native CLI tools, threaded HTTPS clients, a local HTTP server API,
  a WebAssembly app, and Ad-hoc-signed AppKit/CoreText/Metal `.app` bundles
- Result: Mach-O 64-bit executable `x86_64`, `minos 13.0`, ad-hoc signed, runs natively

## Quick start

Prerequisites on the Intel Mac:

- Docker Desktop or Docker Engine with a working `docker` CLI
- Xcode Command Line Tools (provides `xcrun`, `codesign`, and a macOS SDK)
- `python3`, `curl`, `shasum`

```sh
# Build the bundled example
./scripts/build-in-docker.sh examples/hello build/hello

# Run it natively on the Intel Mac
./build/hello

# Build any Blood project (directory containing package.blood or workspace.blood)
./scripts/build-in-docker.sh /path/to/blood-project build/my-tool

# Optional: a Blood workspace/package entry point
./scripts/build-in-docker.sh /path/to/blood-project build/my-tool my.package.main
```

Newer Objective-C/C sources often require a newer SDK than the one in macOS 13's Command Line
Tools. Fetch `MacOSX15.0.sdk` and point `BLOOD_SDK_SRC` at it:

```sh
SDK="$(./scripts/fetch-macos-sdk.sh 15.0)"
BLOOD_SDK_SRC="$SDK" ./scripts/build-in-docker.sh /path/to/project build/app
```

## How it works

1. **Linux container as the Blood host.** The `docker/Dockerfile` Ubuntu 24.04 image installs
   `clang-20` and `lld-20` (Clang 19+ is required for C23 `#embed`, used by several modern Blood
   packages and Objective-C/C sources). The Blood `linux-x86_64` seed compiler for the project's
   pinned version is downloaded (SHA-256 verified when a checksum is configured) into the build
   directory. Docker is used *only* to run the compiler and linker; the output is native Mach-O.
2. **SDK staging.** The local macOS SDK is copied to `build/sdk`. Inside the build container it is
   mounted read-only at `/usr/local/include/macsdk`. That path matters for Blood 0.0.25+: Blood's
   external-package confinement accepts headers under certain host system roots such as
   `/usr/include` and `/usr/local/include`. Mounting the SDK at `/work/sdk` causes external
   packages with C/Objective-C sources to fail with `refused external package ... outside package
   root`. `/usr/local/include/macsdk` keeps the SDK headers inside an allowed root.
3. **Clang wrapper.** `BLOOD_CC` points at `scripts/clang-wrap.sh`, which:
   - answers compiler probes (`--version`, `-dumpmachine`, `-print-*`, `-###`) untouched;
   - rewrites any `x86_64-apple-macosx...` target flag to
     `${BLOOD_DEPLOY_TARGET:-x86_64-apple-macosx13.0}`, so clang emits availability checks and
     weak imports for macOS 13;
   - adds `-isysroot <SDK>` to every compile/link call;
   - adds `-fuse-ld=lld` and the compatibility shim object **only at link** (response-file `@...`
     invocations); adding `-fuse-ld=lld` to compile calls triggers `-Werror` unused-argument
     failures;
   - disables `-Werror=unguarded-availability-new` and `unguarded-availability-new` by default
     because newer SDK headers declare APIs newer than macOS 13. Set
     `BLOOD_STRICT_AVAILABILITY=1` to keep strict checking.
4. **macOS 13 compatibility shim.** `shim/macos13_shim.c` implements:
   - Blood's `os_sync_wait_on_address`, `os_sync_wait_on_address_with_timeout`,
     `os_sync_wake_by_address_any`, and `os_sync_wake_by_address_all` (macOS 14.4+ APIs) on top
     of macOS 13's `__ulock_wait2` / `__ulock_wake`;
   - `__isPlatformVersionAtLeast`, the compiler-rt helper clang emits for `@available()` checks
     on Apple targets (parses `kern.osproductversion` once via `sysctl`).
5. **Minimum OS patch.** Blood hard-codes a 15.0 deployment target. The wrapper's target rewrite
   normally produces `LC_BUILD_VERSION` with `minos 13.0` already; `scripts/patch-macos-minos.py`
   rewrites `LC_BUILD_VERSION` (and `LC_VERSION_MIN_MACOSX` if present) to `13.0`/`13.3` as a
   safety net and for builds whose linker step bypassed the wrapper target rewrite.
6. **Codesign.** Blood invokes `/usr/bin/codesign` at the end of Mach-O linking, so the build image
   provides a no-op `/usr/bin/codesign`. The real ad-hoc signature is applied on the Mac with
   `codesign --force --sign -` by the build script. App bundles may need
   `codesign --force --pagesize 4096 --sign - My.app` for x86-64 page sizes.
7. **Older Blood compilers (`0.0.21`/`0.0.23`)** have an x86-64 Mach-O trap-site relocation bug
   that fails with `unsupported relocation with subtraction expression`. The patches in
   `patches/` port the upstream `0.0.25` fix back so a patched compiler and std-store can be built
   from source. See `AGENTS.md` and `patches/README.md`.

## Tools installed in the build image

- `/usr/bin/clang-20`, `/usr/bin/ld64.lld-20` (via `lld-20`)
- `python3`, `git`, `curl`, `ca-certificates`
- no-op `/usr/bin/codesign`

## Repository layout

```
scripts/build-in-docker.sh      orchestrates SDK staging, seed toolchain, build, patch, sign
scripts/clang-wrap.sh           BLOOD_CC wrapper (target rewrite, sysroot, ld64.lld, shim object)
scripts/patch-macos-minos.py    rewrites Mach-O LC_BUILD_VERSION minos/sdk
scripts/fetch-macos-sdk.sh      downloads a macOS SDK (e.g. 15.0) into build/
shim/macos13_shim.c             os_sync_* + __isPlatformVersionAtLeast compatibility shim
docker/Dockerfile               Ubuntu 24.04 build image with clang-20/lld-20 and no-op codesign
patches/                        Blood compiler patches for x86-64 Mach-O trap sites (0.0.21, 0.0.23)
examples/hello/                 minimal Blood program for smoke testing
PLAN.md                         improvement roadmap
AGENTS.md / .agent              instructions for AI agents working in this repo
```

## Troubleshooting / notes from real builds

| Symptom | Cause / fix |
| --- | --- |
| `invalid preprocessing directive #embed` | Clang older than 19. Use the `clang-20` image from `docker/Dockerfile`. |
| `refused external package ... outside package root` (external package C source) | SDK was mounted outside an allowed system root. Mount it under `/usr/local/include/...` (the build script does this). |
| `unsupported relocation with subtraction expression, symbol '_.fn_...'` | Blood `< 0.0.25` on x86-64 Mach-O. Apply the appropriate patch in `patches/`, rebuild the Blood compiler and std-store, then use that toolchain. |
| `undefined symbol: os_sync_*` | Shim not linked, or build bypassed the wrapper. Ensure link passes `/work/macos13_shim.o`. |
| `undefined symbol: __isPlatformVersionAtLeast` | Same shim; recompile `shim/macos13_shim.c` and relink. |
| `clang: error: argument unused during compilation: '-fuse-ld=lld' [-Werror,...]` | Wrapper added linker-only flag on a compile call; ensure the wrapper adds it only for `@...` link invocations. |
| `-Werror,-Wunguarded-availability-new` | Newer SDK header API used with macOS 13 deployment target. The wrapper disables the error by default; keep `@available` guards in the source for runtime safety. |
| `clang frontend command failed with exit code 139` while compiling ARC C/Objective-C | Clang 19/20 crash on a compound-literal assignment to a struct containing Objective-C object pointers under `-fobjc-arc` (e.g. `state = (State){0};`). Replace with `memset((void *)&state, 0, sizeof(state));` (cast to `void *` silences `-Wnontrivial-memaccess`). |
| `dyld: ... not found` or program refuses to start | Check `otool -l <bin> | grep -A4 LC_BUILD_VERSION` shows `minos 13.0`; some projects also call newer system APIs unguarded — add shims or `@available` guards. |
| Build killed / OOM inside Docker | Large projects and the Blood compiler itself can need far more than Docker's 7.7 GB default. Increase Docker/VM memory, close other containers, keep `BLOOD_JOBS=2` or lower. |
| `dyld` missing APIs on macOS 13 | Some features are hardware/OS-gated even after compilation: Metal ray tracing (MetalRT), Apple GPU-family matrix ops / MSL 3.2 / `MTLResidencySet` (macOS 15), CUDA. These cannot be made to work on an Intel Mac running macOS 13; compile succeeds but the feature fails at runtime. |

## Caveats

- This is an **unofficial** workaround. `macos-x64` is marked cross-compile-only upstream and has
  no CI; behavior outside tested paths may differ.
- The shim covers only the exported `os_sync_*` wait/wake symbols and
  `__isPlatformVersionAtLeast`. Any other macOS 14.4+ API used unguarded needs another shim or
  source guard.
- x86-64 code uses Blood's default `x86-64-v3` (AVX2) unless overridden with `BLOOD_CPU`; Intel
  Haswell / AMD Zen or newer is required.
- The resulting binary is thin `x86_64` only (no arm64 slice / universal binary).
- Newer SDK use on an older OS is not equivalent to running on that OS: compile-time availability
  checks are weakened for the build to succeed, so verify runtime paths on macOS 13.

See `PLAN.md` for known gaps and improvement ideas.
