# Blood compiler patches for x86-64 Mach-O trap sites

Older Blood compilers (tested with `v0.0.21` and `v0.0.23`) emit trap-site
records whose owner offset is a subtraction of two symbols:

```llvm
trunc (i64 sub (i64 ptrtoint (ptr @.fn_HASH to i64),
                i64 ptrtoint (ptr @.lsite_HASH to i64)) to i32)
```

On x86-64 Mach-O, `@.fn_HASH` can be an `external hidden` symbol defined in
another object, and the Mach-O x86-64 assembler rejects symbol differences with
undefined symbols:

```
error: unsupported relocation with subtraction expression, symbol '_.fn_...'
can not be undefined in a subtraction expression
error: cannot compile inline asm
```

Blood `v0.0.25`/`v0.0.26` fixed this by emitting an absolute owner pointer on
x86-64 Mach-O (`site_uses_abs_owner`) plus a matching std decoder. The patches
in this directory port that fix back to `v0.0.23` and `v0.0.21`:

- `blood-v0.0.23-x64-macho-trap-sites.patch`
- `blood-v0.0.21-x64-macho-trap-sites.patch`

Apply from a Blood checkout of the matching tag:

```sh
git apply /path/to/blood-macos-intel/patches/blood-v0.0.23-x64-macho-trap-sites.patch
```

Then build a patched compiler and a std-store from the patched checkout, and use
both when cross-compiling the target project. See `AGENTS.md` for the build
commands.

If you are using Blood `v0.0.25` or newer, these patches are not needed; the
fix is already upstream.
