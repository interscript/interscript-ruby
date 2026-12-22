# CLAUDE.md — interscript-ruby

The Ruby runtime: ISC transliteration engine + the in-gem neural model
runtime (`Interscript::ML`). Project purpose and direction:
`interscript-models` README.

## Facts that bite

- **Canonical code is origin/main.** Work in fresh clones; never trust
  a stale local tree's version files or gemspec.
- Spec suite: `bundle exec rake`. `SKIP_JS=1 SKIP_PYTHON=1` exclude the
  cross-compiler *execution* specs (they read the monorepo's sibling
  `js/test-compiler/` assets); that coverage is owned by rake.yml's
  push matrix, not by the release gate.
- Release: push `v*` tag → `release.yml` → specs → `rubygems/release-gem@v1`
  (trusted publishing, registered for this repo). The `release` rake
  task is hand-rolled (push the built gem) — bundler's own release task
  aborts when the tag already exists.
- `interscript-maps` is pinned `~> 2.5` (the published lineage), NOT
  derived from the gem version. Do not "fix" this into an auto-formula.
- `Interscript::ML` optional deps (onnxruntime, rubyzip, numo-narray)
  load lazily and raise named `LoadError`s.
- ByT5 byte table: ids are byte + 3 with trailing EOS (id 1). Raw
  `text.bytes` is silent garbage.
- Conformance fixtures come from interscript-models and run env-gated
  (`SECRYST_E2E_ZIP`, `CONFORMANCE_VECTORS`).
- `Interscript::WasmEngine` (opt-in, `compiler:`) embeds the
  interscript-rs engine: `lib/interscript/wasm/engine_capi.wasm` is
  vendored at a pinned commit and sha256 (`PROVENANCE.md` next to it,
  pinned by a spec) — rebuild only from that commit, and a bump is an
  engine change that needs the full parity suite. The parity gate over the
  rs golden capture is `spec/wasm_engine_parity_spec.rb` (subset per PR,
  `PARITY_FULL=1` nightly in `wasm-parity-full.yml`); the golden is a
  sibling `../interscript-rs` checkout, never a copy in this repo.
  `docs/wasm-engine.md` is the user-facing contract (loader, packaging,
  memory).
- Ractors: the native extension is Ractor-safe (`rb_ext_ractor_safe` in
  `ext/interscript_native/src/lib.rs` init, via `rb-sys`); per-Ractor state
  lives in `Ractor.current[...]` — engine, `available?` memo, load path,
  DSL parse cache, Stdlib treecache, ISC artifact, wasm runtime. The
  gem-derived lookups (`map_gems`, `map_locations`, `map_aliases`, …) are
  frozen `Ractor.make_shareable` values built eagerly at load on the main
  Ractor (a Ractor cannot call rubygems), and `platform_os` is captured
  there too (`Gem::Platform.local` memoises). The Ruby Interpreter's ISC
  parser (parsanol) is NOT Ractor-safe: `Compiler.parse_isc` (before the
  Isc autoload) and `Isc::Parser.parse_with_callbacks` refuse a non-main
  Ractor with `SystemConversionError` (reversed names, `each:`,
  `Interscript.parse` all land there). `.imp` maps (Ruby DSL) do run in a
  Ractor. Ruby 3.3 cannot autoload or `require` in a Ractor: the bottom of
  `lib/interscript.rb` calls `NativeEngine.available?` and resolves the
  core autoloads (not Isc, not Compiler's optional children, not ML) at
  load when `RUBY_VERSION` is 3.3.x; `available?` checks
  `defined?(InterscriptNative)` first and never requires in a non-main
  Ractor. Spec: `spec/interscript/ractor_spec.rb`.
- rakelib/compile.rake's `define_compile_tasks` override must accept a
  third argument: rake-compiler 1.3.4 passes the rbconfig file path (the
  rb-sys-dock cross build resolves current rake-compiler).

## Laws

- PRs only, never commit to main. Versions are owner decisions.
- Gem/package versions, dependency floors, and supported platforms are
  owner decisions — findings are input, not authority to change them.
