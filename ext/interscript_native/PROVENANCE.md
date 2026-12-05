# PROVENANCE — the native engine's crate

`ext/interscript_native` is the gem's native engine: a magnus binding over the
interscript-rs core, loaded by `Interscript::NativeEngine`. The engine is not
vendored — it is the `interscript` crate, a cargo dependency of the extension
pinned to a commit in `Cargo.toml` and locked in the repository's `Cargo.lock`.
It is the SAME engine the `iscrs` CLI, the npm `@interscript/engine-wasm`
package and the vendored `engine_capi.wasm` run — there is no second engine
and no Ruby transliteration logic behind it.

| | |
| --- | --- |
| source repository | `https://github.com/interscript/interscript-rs` |
| source commit | `ca43a3fc07dc88ac6fb77af906a4362a61e66981` |
| crate version (`Interscript::NativeEngine.version`) | `0.4.2` |
| engine features | none (`default-features = false`, as the wasm module builds it) |
| engine dependencies | the engine's own `Cargo.lock` at that commit (`rake native:lock_check`) |
| declared in | `ext/interscript_native/Cargo.toml`, locked in `Cargo.lock` |

`spec/native_engine_packaging_spec.rb` pins the commit named here to the one
in the manifest, so the two cannot drift apart unnoticed.

## Why a commit, not a crates.io version

crates.io carries `interscript` 0.4.2, which predates the engine API this
binding calls (`Engine::info`/`MapInfo`, `map_dependencies`,
`run_map_tests`). A crate release that carries them replaces the `git`
dependency with a version requirement.

## Why the lock is seeded, not resolved

The engine is a dependency, so the versions of everything it compiles come
from THIS repository's `Cargo.lock`. A fresh resolve once picked
`parsanol` 1.5.44 against the engine's own 1.5.6 — a second engine. The lock
is therefore seeded from the engine's own lock, and `rake native:lock_check`
fails when the engine's runtime dependencies are not the versions the
engine's lock builds.

## Bumping the pin

Bumping the commit is an owner decision: it changes the engine every
`Interscript::NativeEngine` call runs (`lib/interscript/wasm/PROVENANCE.md`
holds the same rule for the wasm module).

```sh
# ext/interscript_native/Cargo.toml: the new rev
bundle exec rake native:lock_seed     # the engine's versions, the extension's packages
bundle exec rake native:lock_check
```

A new lock is reviewed like code: `git diff Cargo.lock`.
