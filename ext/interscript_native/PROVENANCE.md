# PROVENANCE — the native engine's crate

`ext/interscript_native` is the gem's native engine: a magnus binding over the
interscript-rs core, the gem's default engine (`Interscript::NativeEngine`).
The engine is not vendored — it is the `interscript` crate from crates.io, a
cargo dependency of the extension required in `Cargo.toml` and locked in the
repository's `Cargo.lock`.
It is the SAME engine the `iscrs` CLI, the npm `@interscript/engine-wasm`
package and the vendored `engine_capi.wasm` run — there is no second engine
and no Ruby transliteration logic behind it.

| | |
| --- | --- |
| source repository | `https://github.com/interscript/interscript-rs` |
| crate version (`Interscript::NativeEngine.version`) | `0.4.8` |
| source commit | `eb10963` (the `release: bump to 0.4.8` commit the crate was published from) |
| engine features | none (`default-features = false`, as the wasm module builds it) |
| engine dependencies | the engine's own `Cargo.lock` at that commit (`rake native:lock_check`) |
| declared in | `ext/interscript_native/Cargo.toml`, locked in `Cargo.lock` |

`spec/native_engine_packaging_spec.rb` pins the version named here to the one
in the manifest, so the two cannot drift apart unnoticed.

## Why 0.4.8

0.4.4 is the first release with the detector and the reversed-name lookup;
0.4.5 adds `transliterate_each` and the rule-sequence perf line (CharSet
collapse, ordered-parallel candidate prefilters, presence gate); 0.4.7 adds
the reverse-mode surface the binding exposes (`Engine::reverse_stage`, the
`iscrs_transliterate_reverse` / `iscrs_transliterate_reverse_stage` C ABI
exports); 0.4.8 adds the precompiled map bundle (cold-start fast path) and
map-level rababa model-id configs. An engine bump is a version change here, a
reseed, a parity run — never a `cargo update`. `ml` and `fetch` stay off: the
gem's engine carries no ML feature, so rababa funcall maps route to the Ruby
Interpreter (`Interscript::ML`).

## Why the lock is seeded, not resolved

The engine is a dependency, so the versions of everything it compiles come
from THIS repository's `Cargo.lock`. A fresh resolve once picked
`parsanol` 1.5.44 against the engine's own 1.5.6 — a second engine. The lock
is therefore seeded from the engine's own lock, and `rake native:lock_check`
fails when the engine's runtime dependencies are not the versions the
engine's lock builds.

## Bumping the engine

Bumping the version is an owner decision: it changes the engine every
`Interscript.transliterate` call runs (`lib/interscript/wasm/PROVENANCE.md`
holds the same rule for the wasm module).

```sh
# ext/interscript_native/Cargo.toml: the new version
bundle exec rake native:lock_seed     # the engine's versions, the extension's packages
bundle exec rake native:lock_check
PARITY_FULL=1 bundle exec rspec spec/native_engine_parity_spec.rb
```

A new lock is reviewed like code: `git diff Cargo.lock`.
