# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `Interscript::NativeEngine`: the interscript-rs core as this gem's own
  native extension (`ext/interscript_native`, a magnus binding;
  interscript-ruby#892; interscript/interscript-rs#65). Opt-in via
  `compiler: Interscript::NativeEngine`; the default engine is unchanged
  in this release. Parity: the rs golden capture byte-exact through the
  native engine and the Regexp executor. See `docs/native-engine.md`.
- Native-engine parity suite over the same capture
  (`spec/native_engine_parity_spec.rb`; `PARITY_FULL=1` replays every row).
- `Interscript::WasmEngine`: the interscript-rs map engine vendored as
  WebAssembly (`lib/interscript/wasm/engine_capi.wasm`, pinned by
  `PROVENANCE.md` next to it) and embedded through wasmtime-rb (a soft
  dependency: `wasmtime ~> 50.0` is not declared by the gemspec — add it to
  the Gemfile to use the engine). Opt-in via
  `compiler: Interscript::WasmEngine`; the default engine is unchanged in
  this release. See `docs/wasm-engine.md`.
- Wasm-engine parity suite over the interscript-rs golden capture
  (`spec/wasm_engine_parity_spec.rb`; `PARITY_FULL=1` replays every row)
  — the byte-exactness gate for deprecating the compiled-Regexp executor
  (interscript-ruby#886).
- `Interscript::LanguageAware`, the marker for engines that honour the
  `language:` selection (`Interscript::Interpreter`, `Interscript::WasmEngine`).

### Changed

- The gem carries its native engine. The source gem compiles it on install
  (it needs Rust and `git`, and declares `rb_sys` for the build); precompiled
  platform gems ship for Linux (glibc and musl), macOS and Windows, one
  binary per Ruby minor (3.3, 3.4 and 4.0), each stamped with the Ruby range
  it was built for. The engine is skipped on engines that cannot load it and
  with `INTERSCRIPT_NATIVE=0` at install time. Its dependency versions are
  gated against the engine's own lock (`rake native:lock_check`).
- A bare `rake compile` builds the native engine and no longer runs the map
  compiler without arguments; `rake compile[ruby|javascript|python|json_ir, dir]`
  builds the engine first, then the maps.

## [Latest]

See GitHub releases for detailed release notes: https://github.com/interscript/interscript-ruby/releases
