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

- `BLOOD_BUILD_DIR` (default: `<repo>/build`)
- `BLOOD_DOCKER_IMAGE` (default: `blood-macos-x64-builder`)
- `BLOOD_SDK_SRC` (default: `xcrun --sdk macosx --show-sdk-path`)
- `BLOOD_MIN_MACOS` (default: `13.0`)
- `BLOOD_SDK_VERSION` (default: `13.3`)
- `BLOOD_VERSION` (default: `0.0.26`)
- `BLOOD_SEED_SHA256` (default matches the 0.0.26 `linux-x86_64` release asset)

## How the build works (don't break these)

1. **Toolchain**: Blood `0.0.26` `linux-x86_64` seed tarball from GitHub releases
   (`blood-0.0.26-linux-x86_64.tar.gz`, SHA-256
   `48d8559540831112ae35d5699db990eec5176566eee8e3ac29505fd34e62c1e6`), unpacked under
   `build/toolchain/`.
2. **Build image**: `docker/Dockerfile` (Ubuntu 24.04, `clang` 18, `lld` 18 including
   `ld64.lld`, plus a no-op `/usr/bin/codesign` script).
3. **Clang wrapper**: `scripts/clang-wrap.sh` is passed as `BLOOD_CC`. It:
   - leaves `--version`, `-dumpmachine`, `--print-*`, `-###` untouched;
   - prepends `-isysroot $BLOOD_SDK_PATH -fuse-ld=lld` to every compile/link call;
   - appends `$BLOOD_SHIM_OBJ` when the invocation contains a response file (`@...`, i.e. link).
4. **Target flags**: run Blood with `BLOOD_DIRECT_LD=0` and `--target macos-x64`. Do not let
   Blood use its direct-linker path (it probes host macOS tool paths that don't exist in the
   Linux container).
5. **SDK staging**: the Mac's macOS SDK is copied into `build/sdk` and mounted at `/work/sdk`
   because Docker Desktop usually cannot mount `/Library/...` directly.
6. **Shim**: `shim/macos13_shim.c` provides the symbols Blood expects from macOS 14.4+:
   `os_sync_wait_on_address`, `os_sync_wait_on_address_with_timeout`,
   `os_sync_wake_by_address_any`, `os_sync_wake_by_address_all`, implemented with
   `__ulock_wait2` / `__ulock_wake` (present on macOS 13). It is compiled for
   `x86_64-apple-macosx13.0` and linked into the program.
7. **Min OS patch**: Blood links with `LC_BUILD_VERSION` `minos 15.0`. After linking,
   `scripts/patch-macos-minos.py` rewrites it to `13.0` (and `sdk` to `13.3`). Without this the
   binary will not start on macOS 13 (`dyld` refuses).
8. **Codesign**: Blood runs `/usr/bin/codesign` after linking; the container has a no-op script
   for that. `build-in-docker.sh` applies a real ad-hoc signature on the Mac afterwards with
   `codesign --force --sign -`.

## Verification checklist

After a build, confirm:

```sh
file <out>                                  # Mach-O 64-bit executable x86_64
otool -l <out> | grep -A4 LC_BUILD_VERSION  # minos 13.0, sdk 13.3
codesign -dv <out>                          # Signature=adhoc
<out>                                       # runs natively on the Intel Mac
```

For crash/link debugging, check the failing symbols with `nm -u <out>` or rerun the build and read
the `ld64.lld` errors.

## When changing things

- If the program needs more macOS 14.4+ APIs, extend `shim/macos13_shim.c` and rebuild.
- If linking fails with missing `ld64` or sysroot errors, check `scripts/clang-wrap.sh` and make
  sure `BLOOD_CC` points at it and `BLOOD_SDK_PATH` is set.
- See `PLAN.md` for the improvement roadmap and known limitations.
