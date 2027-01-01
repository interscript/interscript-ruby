# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- The default model index pin moves from `index-v21` to `index-v22`
  (43 models + 32 aliases; fixes the 13 artifact URLs broken by the
  WO87 renames and adds the `tha-phonemic-1.0` layer/metric metadata).
  `Interscript::ML::IMF.resolve` downloads
  `index-v22/models-index.yaml` unless `index_url:`,
  `INTERSCRIPT_ML_INDEX` or `SECRYST_INDEX` overrides it.

### Fixed

- `Interscript::ML::IMF.load_index` accepts YAML anchors/aliases, as
  the published index assets carry them since index-v13 (alias entries
  share blocks with their canonical model). Resolving through the
  default index now works end-to-end.

## [3.9.11] — 2026-12-31

### Changed

- The default model index pin moves from `index-v20` to `index-v21`
  (43 models + 32 aliases), adding `fas-vocalized-poetry-1.0`.
  `Interscript::ML::IMF.resolve` downloads
  `index-v21/models-index.yaml` unless `index_url:`,
  `INTERSCRIPT_ML_INDEX` or `SECRYST_INDEX` overrides it.

## [3.9.10] — 2026-12-31

### Added

- The native engine serves `transliterate_each` / `each: true` (every
  to-side `any(...)` alternative in Ruby's enumeration order), reverse
  mode (`call(text, reverse: true)`, the resolved document reversed —
  `Document#reverse` parity), reversed map names (`un-ell-Latn-Grek-…`,
  through the forward document's closure), named stages and
  `Interscript.detect` through the magnus binding
  (`transliterate_each[_stage]`, `transliterate_reverse[_stage]`,
  `detect`). `Interscript.transliterate_each` runs natively.
- The native engine moves to interscript 0.4.8 (crates.io): the
  reverse-mode surface (`Engine::reverse_stage`) and the precompiled
  bundle fast path; the binding pins `interscript_rs` 0.4.8 and
  `Cargo.lock` is reseeded from the engine's own lock.

### Changed

- The Regexp executor (`Interscript::Interpreter`) is now only the
  fallback: legacy `.imp` maps, ML funcall maps (rababa / secryst — the
  gem's engine carries no `ml` feature) and an absent extension.
  Reversed map names and `each:` enumeration are no longer routed to
  it; `Interscript::NativeEngine#call` also takes `reverse:` like the
  deprecated wasm engine. The detector ranks native candidates inside
  the engine (Levenshtein, ties by map id); a custom `distance_computer`
  or another compiler keeps the Ruby loop. Reversed map names,
  `transliterate_each` and `detect` now work in a Ractor.

## [3.9.9] — 2026-12-30

### Added

- `rababa config: "<model-id>"` resolves IMF model-id-shaped keys through
  the models registry (`Interscript::ML::IMF.resolve`, verified cache hit
  or sha256-verified download): `kind: plane` artifacts run the plane
  K-pass model, IMF v1 zips the IMF v1 greedy decode. Registered legacy
  configs (`"200"`) keep the `rababa` gem's CBHG path; unshaped keys keep
  the legacy `No rababa config registered` error without touching the
  index. The native and wasm engines report `Unsupported` for these
  funcall maps and the map routes to the Ruby Interpreter (#926).

## [3.9.8] — 2026-12-30

### Added

- `Interscript::WasmEngine` serves `transliterate_each` / `each: true`
  (every to-side `any(...)` alternative, in Ruby's enumeration order,
  through `iscrs_transliterate_each`), reverse mode (`call(text,
  reverse: true)`, `iscrs_transliterate_reverse` /
  `iscrs_transliterate_reverse_stage`), and reversed map names
  (`un-ell-Latn-Grek-…`, through the forward document's closure).
  `Interscript.transliterate_each` takes `compiler:` like
  `transliterate`.

### Changed

- The wasm engine's vendored C-ABI module is rebuilt from interscript-rs
  0.4.7 (tag `v0.4.7`, `a679978`): 2 567 593 bytes, sha256 `b7c41283…`,
  twenty `iscrs_*` exports (was seventeen).

## [3.9.7] — 2026-12-29

### Changed

- The native extension uses magnus 0.9.5 from crates.io: its `rb_len_t` fix
  for Ruby 4.1 on Windows replaces the patched 0.9.4 copy that was vendored
  in `vendor/magnus` (removed).
- The map-gem registry is read from the JSON projection
  (`interscript-maps.json`, shipped beside `interscript-maps.yaml` by
  interscript-maps 3.3.3) when present, falling back to the YAML otherwise.
  With the projection present, `require "interscript"` no longer loads psych
  — the dominant share of the cold start (interscript-rs#87).

## [3.9.6] — 2026-12-28

### Changed

- The native engine moves to interscript 0.4.5 (crates.io): the rule-sequence
  perf line — anchor-aware first-char prefilter and chunked scan, second-char
  candidate prefilter, sequential-run presence gate, no-copy no-match passes,
  single-char `any("…")` sets collapsed to one `CharSet` instruction, and the
  candidate prefilters on the ordered parallel path. Rule-heavy maps run far
  faster (e.g. `un-ara-Arab-Latn-2017`, `odni-kor-Hang-Latn-2015`,
  `kp-kor-Hang-Latn-2002`); the corpus-wide re-ranking is interscript-rs#86.
- `each: true` rebuilds a parallel group's compiled tree per combination
  (#917).
- The cross build uses the released rake-compiler-dock 1.13.0: the Ruby 4.1
  platform binaries are now built against Ruby 4.1.0 final (same ABI as the
  4.1.0-preview2-built binaries they replace). The local cross-build action
  is rebased on the 1.13.0 image (`.github/actions/cross-gem-rcd`).
- The *-linux-gnu platform gems require glibc >= 2.34 (RHEL 9, Debian 12,
  Ubuntu 22.04+): the cross-build image is Ubuntu 22.04. On older systems
  install the source gem (`gem install interscript --platform=ruby`).

## [3.9.5] — 2026-12-26

### Changed

- Ruby 4.1.0: the Regexp executor and ISC parsing run on parsanol's native
  tier on Ruby 4.1. parsanol 1.8.21.6 cross-builds a Ruby 4.1 native library
  into every Linux and macOS platform gem (parsanol-ruby#750), so a plain
  `gem install interscript` on 4.1 no longer lands on parsanol's FFI tier
  (whose parse errors carry less detail — parsanol-ruby#752). The suite is
  518 examples / 0 failures on Ruby 4.1.0 with the published parsanol gem;
  the development Gemfile drops its 4.1 source-build workaround.
- The release's Ruby 4.1 smoke legs run on Ruby 4.1.0 final (ruby/setup-ruby
  v1.350.0): the 4.1 platform binaries — cross-built against 4.1.0-preview2,
  whose ABI (8) is the one 4.1.0 declares — are smoke-tested on the released
  Ruby on every Linux and macOS platform.

## [3.9.4] — 2026-12-25

### Changed

- Ruby 4.1.0 (released 2026-12-25) is certified: the Ruby 4.1 platform
  binaries shipped since 3.9.2 (cross-built against 4.1.0-preview2) load on
  4.1.0 final — verified on arm64-darwin with the native engine, the Regexp
  executor, ISC parsing and `detect`; the suite is 518 examples / 0 failures
  on 4.1.0 with parsanol built from source. No code change.

## [3.9.3] — 2026-12-25

### Added

- x64-mingw-ucrt ships a Ruby 4.1 binary: magnus 0.9.4 is vendored with the
  `rb_len_t` fix for Ruby 4.1's widened C API (interscript-ruby#909).

### Fixed

- The x64-mingw-ucrt cross build uses xpack mingw-w64-gcc 15.2.0-2: rustc
  1.101's windows-gnu native TLS needs binutils >= 2.44, and the previous
  toolchain (binutils 2.42) produced binaries that crashed at the first
  `thread_local` access (interscript-ruby#909).

## [3.9.2] — 2026-12-23

### Added

- Ruby 4.1 support: the cross build uses the rake-compiler-dock 1.13.0.rc2
  base (carrying Ruby 4.1.0), and `Gemfile` builds parsanol from source on
  Ruby 4.1 (interscript-ruby#907).
- Ractor support: the native extension is Ractor-safe with per-Ractor
  state (interscript-ruby#906).

### Fixed

- Ruby 3.3: the wasm engine preload no longer fails when wasmtime is absent
  (musl smoke).

## [3.9.1] — 2026-12-07

- Version bump only (no code change from 3.9.0).

## [3.9.0] — 2026-12-05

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
