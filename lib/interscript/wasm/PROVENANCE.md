# PROVENANCE — `engine_capi.wasm`

The Interscript map engine ([interscript-rs](https://github.com/interscript/interscript-rs))
compiled to WebAssembly behind its C ABI (`src/capi.rs`, feature `capi`), vendored
into this gem as the payload `Interscript::WasmEngine` runs under wasmtime-rb.
It is the SAME engine the `iscrs` CLI and the npm `@interscript/engine-wasm`
package run — there is no second engine and no Ruby transliteration logic
behind it.

| | |
| --- | --- |
| source repository | `https://github.com/interscript/interscript-rs` |
| source commit | `a679978784c11e3598c2a246405bf1d3b86d03b0` (tag `v0.4.7`, release: bump to 0.4.7) |
| crate version (`iscrs_version`) | `0.4.7` |
| build script | `tools/wasm/build.sh` (step 3: `cargo build --release --target wasm32-unknown-unknown --lib --no-default-features --features capi`, then `wasm-opt -Oz`) |
| rustc | `1.98.0 (88d9e12ae 2026-08-18)` (rustup toolchain `1.98.0-aarch64-apple-darwin`) |
| wasm-opt | binaryen `version 130` (`-Oz`; the copy wasm-pack 0.15.2 downloads) |
| built | 2026-12-30 |
| file | `lib/interscript/wasm/engine_capi.wasm` |
| size | 2 567 593 bytes |
| sha256 | `b7c41283000268ca9c2af633a6fe9640c7de695d8ea91a657c95b9beb8685796` |

The sha256 is the sha of the clean build on 2026-12-30 from that commit
(wasm-pack 0.15.2, wasm-bindgen 0.2.130). `spec/interscript/wasm/provenance_spec.rb`
pins the vendored bytes to this digest, so a rebuilt or edited module cannot
ship silently: a new module means a new row here.

## Rebuilding

```
git clone https://github.com/interscript/interscript-rs && cd interscript-rs
git checkout v0.4.7
rustup toolchain install 1.98.0 && rustup target add wasm32-unknown-unknown --toolchain 1.98.0
RUSTUP_TOOLCHAIN=1.98.0 tools/wasm/build.sh out      # builds both modules
shasum -a 256 out/capi/engine_capi.wasm               # must equal the sha256 above
```

Rebuild ONLY from the pinned commit. Bumping the commit is an owner decision:
it changes the engine every `Interscript::WasmEngine` call runs, so it needs the
full parity suite (the nightly `wasm-parity-full` workflow) re-recorded against
the new bytes before it lands.

## The import object

The module is not import-free: parsanol 1.5.6 enables `getrandom/wasm_js` on
wasm32, so the wasm-bindgen runtime comes along. It declares six imports;
`Interscript::Wasm::Runtime` defines every import the module declares, by the
STABLE part of its name (the `_<hash>` suffix is wasm-bindgen's and moves with
its version), and counts which are reached:

| import | signature | reached from the `iscrs_*` exports |
| --- | --- | --- |
| `__wbindgen_placeholder__.__wbg_getRandomValues_<hash>` | `(i32, i32)` | yes — once per bundle load; the host writes `len` bytes at `ptr` (outputs do not depend on them) |
| `__wbindgen_placeholder__.__wbindgen_describe` | `(i32)` | no (no-op) |
| `__wbindgen_placeholder__.__wbindgen_object_drop_ref` | `(i32)` | no (no-op) |
| `__wbindgen_externref_xform__.__wbindgen_externref_table_grow` | `(i32) -> i32` | no (returns `-1`) |
| `__wbindgen_externref_xform__.__wbindgen_externref_table_set_null` | `(i32)` | no (no-op) |
| `__wbindgen_externref_xform__.__wbindgen_externref_statics_end` | `() -> i32` | no (returns `0`) |

Making the module import-free is a dependency decision in interscript-rs
(parsanol's `wasm_js` feature), not something this gem works around.

## Memory contract (what the host implements)

From the `src/capi.rs` module documentation and `tests/wasm_capi.rs`, the
reference host:

* 32-bit pointers/lengths, lengths in bytes. Inputs: `iscrs_alloc(len)`, write
  the bytes, call, `iscrs_free(ptr, len)`.
* Every string export writes `(ptr, len)` through its last two parameters — an
  8-byte `iscrs_alloc` cell serves both (`p` and `p + 4`); copy the bytes out,
  then `iscrs_free(ptr, len)` exactly once. Empty output = null pointer, 0.
* Allocations grow linear memory: never cache the memory base across calls.
* Status: `0` ok, `1` partial bundle load, `-1` invalid argument, `-2` engine
  error (`iscrs_last_error`), `-3` caught panic (on wasm32 a panic is a trap).
* UTF-8 in, UTF-8 out; invalid input bytes become U+FFFD.

License: BSD-3-Clause (the interscript-rs crate's).
