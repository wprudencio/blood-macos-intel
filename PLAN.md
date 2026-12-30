# Improvement plan

Status of the current workaround in `main`, and ideas to make it cleaner and more robust.

## Current state

- [x] Cross-compile Blood 0.0.26 programs for `macos-x64` from a Linux Docker build host
- [x] Link against the local `MacOSX13.3.sdk` with Clang 18 + `ld64.lld`
- [x] Shim `os_sync_*` wait/wake APIs with `__ulock_wait2` / `__ulock_wake`
- [x] Patch `LC_BUILD_VERSION` from `minos 15.0` to `13.0`
- [x] Ad-hoc codesign output on the Mac
- [x] Minimal `examples/hello` smoke test
- [x] End-to-end test of the `build-in-docker.sh` script (bundled `examples/hello` builds and runs natively)
- [ ] Stress test threaded/sync primitives on macOS 13 hardware
- [ ] Document exact failure modes when a program uses other macOS 14.4+ APIs

## Phase 1 — Reproducibility

- [ ] Pin the Docker base image by digest (`ubuntu:24.04@sha256:...`) and Clang/lld package versions
- [ ] Record SHA-256 of `blood-0.0.26-linux-x86_64.tar.gz` in a manifest file (currently only in
      script/AGENTS defaults)
- [ ] Support a pre-populated toolchain/tarball cache (`BLOOD_TOOLCHAIN_TARBALL`) to avoid
      re-downloading 138 MB
- [ ] Make SDK staging incremental (skip copy if unchanged) and avoid duplicating 563 MB on every
      fresh `build/` directory
- [ ] Test script from a clean checkout + empty `build/` directory
- [ ] Add a `Makefile` or simple task runner (`make example`, `make clean`)

## Phase 2 — Less patching / deeper correctness

- [ ] **Build a patched Blood compiler instead of patching Mach-O after linking.**
      Patch `compiler/codegen/target_profile.blood` and `compiler/drive_core/toolchain/link_apple.blood`
      to allow a `13.0` deployment floor for `macos-x64`, build Blood itself from the Linux seed,
      and cross-compile without the binary post-processing step.
- [ ] Investigate why `macos-x64` is marked cross-compile-only upstream and which paths are
      untested (e.g. x86_64 native asm park path, TLS roots, crash unwinding).
- [ ] Harden the shim:
  - [ ] Match `os_sync_wait_on_address*` semantics exactly (return values for mismatch, `EINTR`,
        `ETIMEDOUT`, invalid `size`/flags)
  - [ ] Validate `size == 4` and reject unsupported flags with `EINVAL`
  - [ ] Test wake-one vs wake-all races, timeout precision, spurious wakeups
  - [ ] Test process-shared vs private waits if Blood ever uses shared waits
- [ ] Check whether `__ulock_wake` needs `ULF_NO_ERRNO` or different return-value translation
- [ ] Audit all imported symbols of a built binary against macOS 13's `libSystem` exports
      (e.g. `nm -u` / `dyld_info -imports` + SDK `.tbd` check)
- [ ] Explore supporting macOS 12 (Monterey) if `__ulock_wait2` is available there

## Phase 3 — Testing and validation

- [ ] Add example programs covering:
  - [ ] threads / channels / timed waits (exercises the `os_sync` shim)
  - [ ] HTTPS fetch (TLS roots path via Security/CoreFoundation dlsym)
  - [ ] local HTTP server (`serve`-style workloads)
  - [ ] PDF / Office / document parsing (large code paths)
  - [ ] `blood check` / `blood lint` / `blood test` compatibility smoke
- [ ] Add `scripts/verify-binary.sh` that checks `file`, `otool -l`, `codesign -dv`, and runs a
      smoke command
- [ ] Compare behavior against the official arm64 macOS build on the same inputs where possible
- [ ] Document performance on Intel hardware (compile time, binary startup, crawl/scrape speed)
- [ ] Optional CI: GitHub Actions can only build, not run on macOS 13 Intel; consider a self-hosted
      Intel Mac runner or a macOS 13 VM runner for smoke tests

## Phase 4 — Packaging and distribution

- [ ] Decide whether to keep the binary thin `x86_64` or attempt a universal binary by also
      cross-compiling `macos-arm64` from the Linux host and combining with `lipo`
- [ ] Investigate macOS Gatekeeper / quarantine handling for distributed binaries
- [ ] Add release workflow: tag → build example → attach artifact + checksums
- [ ] Add license/notice files if a shim is distributed (shim itself is original code)

## Phase 5 — Upstream / maintenance

- [ ] Open an upstream Blood issue/PR for macOS x64 host support or older macOS floor
- [ ] Track Blood releases: update `BLOOD_VERSION`, `BLOOD_SEED_SHA256`, and check whether the
      `os_sync_*` shim is still needed
- [ ] Track Xcode CLT SDK versions and default `BLOOD_SDK_VERSION`
- [ ] Remove workarounds once upstream Blood supports Intel macOS or a lower deployment target

## Open questions

- Does any Blood code path call other macOS 14.4+ symbols (e.g. `os_sync_*` via direct asm
  intrinsics on x86_64, or new `std` capabilities discovered by dlsym)?
- How should failures be surfaced if the program imports a symbol absent on macOS 13?
- Is it better to patch the compiler's minimum OS or post-process the Mach-O load commands?
- Can the shim be replaced by compiling Blood's std with a compatibility macro / feature flag?
