# Improvement plan

Status of the workaround in `main`, and ideas to make it cleaner and more robust.

## Current state

- [x] Cross-compile Blood programs for `macos-x64` from a Linux Docker build host
- [x] Build image on Ubuntu 24.04 with Clang 20 + LLD 20 (C23 `#embed` support)
- [x] Automatic local SDK staging; optional `scripts/fetch-macos-sdk.sh` for MacOSX15.0 SDK
- [x] Link against local `MacOSX13.3.sdk` or newer SDK with `ld64.lld`
- [x] Shim `os_sync_*` wait/wake APIs with `__ulock_wait2` / `__ulock_wake`
- [x] Shim `__isPlatformVersionAtLeast` for clang `@available()` lowering
- [x] Rewrite target triple to macOS 13.0 in clang wrapper; patch Mach-O minos/sdk as fallback
- [x] Avoid external-package confinement failures by mounting SDK under `/usr/local/include/macsdk`
- [x] Add link-only `-fuse-ld=lld` + shim injection (avoid `-Werror` unused-flag errors)
- [x] Relax `-Werror=unguarded-availability-new` by default with an env override
- [x] Port x86-64 Mach-O trap-site fix to Blood 0.0.21 and 0.0.23 (patches in `patches/`)
- [x] Document ARC clang-19/20 crash workaround (compound literal struct assignment -> memset)
- [x] Ad-hoc codesign output on the Mac; document pagesize 4096 for `.app` bundles
- [x] Bundled `examples/hello` smoke test
- [x] Document hardware/OS limits (MetalRT, Apple GPU matrix ops/MSL 3.2/MTLResidencySet, CUDA)
- [ ] Automate patched compiler + std-store build for Blood 0.0.21/0.0.23 in a script
- [ ] End-to-end automated tests across representative project types

## Phase 1 — Reproducibility

- [ ] Pin the Docker base image by digest (`ubuntu:24.04@sha256:...`) and Clang/lld package versions
- [ ] Record per-version Blood seed SHA-256 values in a manifest file
- [ ] Add pre-populated toolchain tarball/SDK cache reuse (`BLOOD_TOOLCHAIN_TARBALL`,
      `BLOOD_SDK_CACHE`) to avoid repeated downloads/copies
- [ ] Make SDK staging incremental/hash-checked to avoid copying 300-900 MB repeatedly
- [ ] Add a `Makefile` or task runner (`make example`, `make fetch-sdk`, `make clean`)
- [ ] Test script from a clean checkout + empty `build/` directory in CI/Docker

## Phase 2 — Less patching / deeper correctness

- [ ] **Automate patched Blood compiler builds** for 0.0.21/0.0.23:
  download source tag, apply `patches/`, build `--dev` (or release with RAM guard), build
  `--std-store`, wire resulting compiler/store into `build-in-docker.sh` via env
- [ ] Investigate whether Blood 0.0.24 already has the x86-64 Mach-O trap-site fix; update
      `patches/README.md`
- [ ] Harden the shim:
  - [ ] Match `os_sync_wait_on_address*` semantics exactly (mismatch, `EINTR`, `ETIMEDOUT`, flags)
  - [ ] Validate `size == 4` / unsupported flags
  - [ ] Test wake-one vs wake-all races, timeout precision, spurious wakeups
  - [ ] Thread-safety of `__isPlatformVersionAtLeast` version cache (benign race today)
- [ ] Audit sibling APIs in Blood std for other macOS 14.4+/15+ symbols on Darwin targets
- [ ] Evaluate lowering the wrapper target for projects that use newer Swift/Metal APIs (already
      disabled availability errors; runtime guards still required)
- [ ] Optionally provide an automated check of imported symbols against a macOS 13 `.tbd` set

## Phase 3 — Testing and validation

- [ ] Add example programs covering:
  - [ ] threads / channels / timed waits (exercises the `os_sync` shim)
  - [ ] HTTPS fetch (TLS roots path via Security/CoreFoundation dlsym)
  - [ ] local HTTP server
  - [ ] WebAssembly target (needs `wasm-ld` in the image; document/verify)
  - [ ] AppKit/CoreText/Metal GUI app bundle
- [ ] Add `scripts/verify-binary.sh` checking `file`, `otool -l`, `codesign -dv`, and running a
      smoke command
- [ ] Compare behavior against official arm64 macOS builds where possible
- [ ] Document performance/limits on Intel hardware and known GPU-gated features

## Phase 4 — Packaging and distribution

- [ ] Decide whether to keep thin `x86_64` or attempt universal binaries
- [ ] Document Gatekeeper/quarantine handling for distributed binaries
- [ ] Add app-bundle packaging helper (Info.plist template, icon, codesign `--pagesize 4096`)
- [ ] Add release workflow: tag -> build example -> attach artifact + checksums

## Phase 5 — Upstream / maintenance

- [ ] Open upstream Blood issues/PRs for macOS x64 host support or older macOS floor
- [ ] Track Blood releases: update seed checksums, SDK defaults, and whether shims are still needed
- [ ] Track Xcode CLT SDK versions and default `BLOOD_SDK_VERSION`
- [ ] Remove workarounds once upstream Blood supports Intel macOS or a lower deployment target

## Open questions

- Which macOS 13 runtime features are missing in modern Blood `pkg/ui`/GPU apps beyond the known
  unreachable Metal/GPU-gated paths?
- Should the wrapper default to a newer SDK (15.0) or only use it when requested?
- How to handle Blood projects pinning toolchains older than 0.0.21 or newer versions needing
  syntax incompatible with the old compiler?
- Can the trap-site fix be applied without rebuilding std by post-processing IR for small projects?
