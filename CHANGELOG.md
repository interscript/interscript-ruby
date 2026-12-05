# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `Interscript::NativeEngine`: the interscript-rs core as this gem's own
  native extension (`ext/interscript_native`, a magnus binding;
  interscript-ruby#892; interscript/interscript-rs#65) — and the gem's
  default engine (interscript-ruby#893). It hands a map to the Regexp
  executor when it cannot serve it: a reversed map name, an ML funcall, a
  legacy `.imp` map, `transliterate_each`, and everything when the
  extension is absent (JRuby, TruffleRuby). A compiled engine reports which
  of the two serves it (`#native?`, `#fallback_reason`). Loads the corpus
  8x faster than the Regexp executor and replays the golden capture 169x
  faster at half the memory (interscript-rs#67). Parity: the rs golden
  capture byte-exact through the native engine and the Regexp executor.
  See `docs/native-engine.md`.
- Native-engine parity suite over the same capture
  (`spec/native_engine_parity_spec.rb`, strict; `PARITY_FULL=1` replays
  every row) and the routing suite (`spec/interscript/default_engine_spec.rb`).
- `Interscript::WasmEngine`: the interscript-rs map engine vendored as
  WebAssembly (`lib/interscript/wasm/engine_capi.wasm`, pinned by
  `PROVENANCE.md` next to it) and embedded through wasmtime-rb (a soft
  dependency: `wasmtime ~> 50.0` is not declared by the gemspec — add it to
  the Gemfile to use the engine). Opt-in via
  `compiler: Interscript::WasmEngine`. See `docs/wasm-engine.md`.
- Wasm-engine parity suite over the interscript-rs golden capture
  (`spec/wasm_engine_parity_spec.rb`; `PARITY_FULL=1` replays every row)
  — the byte-exactness gate for deprecating the compiled-Regexp executor
  (interscript-ruby#886).
- `Interscript::LanguageAware`, the marker for engines that honour the
  `language:` selection (`Interscript::Interpreter`, `Interscript::NativeEngine`,
  `Interscript::WasmEngine`).

### Changed

- **The default engine is the native engine.** An omitted `compiler:` selects
  `Interscript::NativeEngine` on `transliterate`, `load`,
  `transliterate_file`, the CLI and the detector; `compiler:
  Interscript::Interpreter` selects the Regexp executor explicitly. Outputs
  are byte-identical on the whole golden capture (16,322 rows / 453 maps);
  what differs is speed and memory (interscript-rs#67: the corpus loads 8x
  faster, the golden capture replays 169x faster), plus the two constructs
  the Regexp executor could not run — a capture with a reference in
  parallel, and `to upcase` — which the native engine executes.
- The gem carries its native engine. The source gem compiles it on install
  (it needs Rust, and declares `rb_sys` for the build); precompiled platform
  gems ship for Linux (glibc and musl), macOS and Windows, one binary per
  Ruby minor (3.3, 3.4 and 4.0), each stamped with the Ruby range it was
  built for. The engine is the `interscript` crate 0.4.3 from crates.io,
  recorded in `ext/interscript_native/PROVENANCE.md`; its dependency versions
  are gated against the engine's own lock (`rake native:lock_check`). The
  engine is skipped on engines that cannot load it and with
  `INTERSCRIPT_NATIVE=0` at install time.
- The gem's license is BSD-3-Clause (was BSD-2-Clause), as the rest of
  Interscript.
- A bare `rake compile` builds the native engine and no longer runs the map
  compiler without arguments; `rake compile[ruby|javascript|python|json_ir, dir]`
  builds the engine first, then the maps.

### Deprecated

- `Interscript::WasmEngine`: the native engine made it redundant. It warns
  once when selected and is removed in the next major release.

### Fixed

- `Interscript.transliterate_each` crashed with `NoMethodError` when no rule
  offered an alternative for the input; it now yields the one result.

## [Latest]

See GitHub releases for detailed release notes: https://github.com/interscript/interscript-ruby/releases
