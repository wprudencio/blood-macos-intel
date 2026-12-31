# Agent instructions

Goal: build Blood programs into native **Intel macOS (macOS 13 / x86_64)** binaries using a Linux
Docker container only as the build host. The produced executable must run natively on the Mac.

## Do not

- Do **not** try to install the Blood toolchain natively on the Intel Mac: no macOS x86_64 host
  binary is published.
- Do **not** run the resulting program inside Docker. Only compilation happens in the container.
- Do **not** commit build outputs, staged SDKs, Blood tarballs, caches, or application-specific
  artifacts. `build/` is gitignored.
- Do **not** leave application-specific names (product names, private project names) in this repo;
  keep it generic.

## Golden path

```sh
# Prerequisites: docker CLI works, xcrun --sdk macosx --show-sdk-path returns an SDK, python3 present
./scripts/build-in-docker.sh examples/hello build/hello
./build/hello
```

For another project:

```sh
./scripts/build-in-docker.sh <project-dir> <output-binary> [entry]
```

Useful environment overrides:

- `BLOOD_VERSION` (default: `0.0.26`) — must match the project's pinned toolchain in
  `workspace.blood` / `package.blood` / `package.lock`
- `BLOOD_SEED_SHA256` (default known checksum for `0.0.26`; empty skips verification)
- `BLOOD_BUILD_DIR` (default: `<repo>/build`)
- `BLOOD_DOCKER_IMAGE` (default: `blood-macos-x64-builder`)
- `BLOOD_SDK_SRC` (default: `xcrun --sdk macosx --show-sdk-path`; can point at a fetched
  `MacOSX15.0.sdk` from `scripts/fetch-macos-sdk.sh`)
- `BLOOD_MIN_MACOS` (default: `13.0`)
- `BLOOD_SDK_VERSION` (default: `13.3`)
- `BLOOD_CPU` (optional; passed to Blood; default Blood x86-64-v3 needs AVX2/Haswell+)
- `BLOOD_JOBS` (default: `2`; lower if Docker OOMs)
- `BLOOD_STRICT_AVAILABILITY=1` (keeps unguarded-availability-new as errors)

## How the build works (don't break these)

1. **Toolchain**: Blood `linux-x86_64` release seed unpacked under `build/toolchain/`.
   Default `0.0.26` seed SHA-256 is
   `48d8559540831112ae35d5699db990eec5176566eee8e3ac29505fd34e62c1e6`. Projects pin their own
   toolchain version (e.g. `0.0.21`, `0.0.25`, `0.0.28`); use the matching seed.
2. **Build image**: `docker/Dockerfile` (Ubuntu 24.04, `clang-20`, `lld-20`, no-op
   `/usr/bin/codesign`). Clang 19+ is needed for C23 `#embed`.
3. **SDK staging and confinement**: the Mac SDK is copied to `build/sdk`. Inside the build
   container it must be mounted at **`/usr/local/include/macsdk`** (read-only) and exposed as
   `BLOOD_SDK_PATH=/usr/local/include/macsdk`. Blood 0.0.25+ rejects external-package C/ObjC
   sources that read headers from paths outside its allowed system roots; `/work/sdk` fails,
   `/usr/local/include/...` is allowed.
4. **Clang wrapper**: `scripts/clang-wrap.sh` is passed as `BLOOD_CC`. It:
   - leaves `--version`, `-dumpmachine`, `--print-*`, `-###` untouched;
   - rewrites Apple x86_64 target flags to `BLOOD_DEPLOY_TARGET`
     (`x86_64-apple-macosx13.0`);
   - adds `-isysroot $BLOOD_SDK_PATH` on compile/link;
   - adds `-fuse-ld=lld` and `$BLOOD_SHIM_OBJ` **only** on link invocations containing an `@...`
     response file. Never add `-fuse-ld=lld` to compile calls: `-Werror` rejects it as unused;
   - adds `-Wno-error=unguarded-availability-new -Wno-unguarded-availability-new` to compile
     calls by default (newer SDK headers / older deployment target).
5. **Target flags**: run Blood with `BLOOD_DIRECT_LD=0` (not needed if wrapper handles links, but
   keep direct-ld off) and `--target macos-x64`. The wrapper changes clang's deployment target to
   13.0; `scripts/patch-macos-minos.py` also rewrites `LC_BUILD_VERSION` as a fallback.
6. **Shim**: `shim/macos13_shim.c` supplies:
   - `os_sync_wait_on_address`, `os_sync_wait_on_address_with_timeout`,
     `os_sync_wake_by_address_any`, `os_sync_wake_by_address_all` via `__ulock_wait2` /
     `__ulock_wake`;
   - `__isPlatformVersionAtLeast` for clang's `@available()` lowering (reads
     `kern.osproductversion` via sysctl).
   It is compiled for `x86_64-apple-macosx13.0` and linked into the final executable.
7. **Min OS patch**: `scripts/patch-macos-minos.py` rewrites Mach-O `LC_BUILD_VERSION`/`LC_VERSION_MIN_MACOSX`
   `minos` to 13.0 and `sdk` to 13.3 (idempotent; needed because Blood's floor is 15.0).
8. **Codesign**: Blood runs `/usr/bin/codesign`; the container's copy is a no-op. The script applies
   `codesign --force --sign -` on the Mac. For `.app` bundles use
   `codesign --force --pagesize 4096 --sign - App.app`.
9. **Package fetch**: when the project has `package.lock` or `workspace.lock`, run
   `blood pkg fetch` in the container before building. Dependencies cache under `build/cache`.

## Older Blood compilers (`0.0.21`, `0.0.23`) — x86-64 Mach-O trap-site bug

Blood `<0.0.25` fails compiling x86-64 Mach-O shards with:

```
error: unsupported relocation with subtraction expression, symbol '_.fn_...' can not be undefined in a subtraction expression
error: cannot compile inline asm
```

Cause: trap-site records use `owner - site` symbol subtraction; on x86-64 Mach-O the owner
`@.fn_*` can be an external hidden symbol in another object, which the assembler rejects. Blood
`0.0.25+` fixed this with an absolute owner pointer (`site_uses_abs_owner`). Patches porting that
fix back are in `patches/`:

- `patches/blood-v0.0.21-x64-macho-trap-sites.patch`
- `patches/blood-v0.0.23-x64-macho-trap-sites.patch`

Build a patched compiler + matching std-store on Linux (inside Docker), then use it for the
project:

```sh
# In a container with a Linux x86_64 Blood seed of the same version:
cd /work/blood-checkout          # tag v0.0.23 or v0.0.21, clean
git apply /work/repo/patches/blood-v0.0.23-x64-macho-trap-sites.patch
seed=/work/seed/blood            # seed compiler for the same version
"$seed" load --stage-only .
"$seed" build --dev blood.drive.main -o /work/blood-new   # --dev uses far less RAM than release
# Build the patched std-store from the patched checkout:
/work/blood-new build --std-store /work/std-store
# Then build the target project with:
BLOOD=/work/blood-new BLOOD_STD_STORE=/work/std-store ... blood build --target macos-x64 ...
```

Notes:
- Building the Blood compiler in release mode can need >8 GB RAM; `--dev` is much safer inside
  Docker Desktop's default 7.7 GB VM but produces a slower compiler.
- `blood build --std-store DIR` writes a sealed K2 sysroot; pass `BLOOD_STD_STORE=DIR` when
  compiling another project so the patched std decoder (`prof_site_decode` handling `fn_off == 0`)
  is used.
- If a source file crashes clang 19/20 under `-fobjc-arc` (`clang frontend command failed with
  exit code 139`) on a compound-literal assignment to a struct containing Objective-C object
  pointers (`state = (State){0};`), replace it with
  `memset((void *)&state, 0, sizeof(state));` in a local build copy. The cast avoids
  `-Werror,-Wnontrivial-memaccess`.

## Verification checklist

After a build, confirm:

```sh
file <out>                                  # Mach-O 64-bit executable x86_64
otool -l <out> | grep -A4 LC_BUILD_VERSION  # minos 13.0, sdk 13.3
codesign -dv <out>                          # Signature=adhoc
<out>                                       # runs natively on the Intel Mac
```

For app bundles, test both CLI/--help and GUI launch via `open`. If a program fails at runtime
with missing symbols, inspect imports with `nm -u <out>` and check whether the API exists on
macOS 13; add a shim or mark the feature unsupported.

## When changing things

- Extend `shim/macos13_shim.c` if a project uses another macOS 14.4+ symbol; recompile it for
  `x86_64-apple-macosx13.0` with the staged SDK.
- If linking fails with missing `ld64`/sysroot errors, check `scripts/clang-wrap.sh`,
  `BLOOD_SDK_PATH`, and that the SDK sits under `/usr/local/include/...` in the container.
- If a Blood compiler rejects a workspace toolchain pin, use the matching seed version; newer
  compilers may refuse older pins and newer syntax may not compile with older compilers.
- Huge projects (or building the compiler itself) may need more Docker memory; prefer
  `BLOOD_JOBS=2` or lower and `--dev` compiler builds.
- See `PLAN.md` for the improvement roadmap and known limitations.
