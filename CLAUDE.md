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
  Ractor. WasmEngine and Wasm are preloaded only when `require "wasmtime"`
  succeeds (the wasm engine is opt-in and loads yeptris; on musl
  RubyGems resolves yeptris to the gnu gem). Spec:
  `spec/interscript/ractor_spec.rb`.
- rakelib/compile.rake's `define_compile_tasks` override must accept a
  third argument: rake-compiler 1.3.4 passes the rbconfig file path (the
  rb-sys-dock cross build resolves current rake-compiler).
- Ruby 4.1 (4.1.0 final, released 2026-12-25): rb-sys 0.9.130 has no Rust
  stable-API impl for 4.1, so the ext's rb-sys dependency enables
  `stable-api-compiled-fallback` (Rust impl on 3.3–4.0, compiled stable
  API on 4.1). The 4.1 platform binaries are cross-built against the rc2
  image's 4.1.0-preview2 and load on 4.1.0 final (verified on arm64-darwin:
  native engine, Regexp executor, ISC parse, detect; the suite is 518/0 on
  4.1.0 with parsanol built from source). CI matrix runs 3.3, 3.4, 4.0, 4.1
  — "4.1" resolves to the released 4.1.0 since ruby/setup-ruby v1.350.0
  (ruby/setup-ruby#996; before that it was 4.1.0-preview2). 4.1 is excluded
  on windows: setup-ruby has no Windows 4.1 build. BUILD_RUBIES is
  "3.3,3.4,4.0,4.1". The cross build uses the local
  `.github/actions/cross-gem-rc2` action (ported from eikogram-svg-ruby):
  rb_sys 0.9.130 pins rake-compiler-dock = 1.12.0 (no Ruby 4.1) and the
  published rbsys/*:docker-rake-compiler-dock-1.13 images (1.13.0.rc1)
  fail to cross-build off x86_64-linux (their --build bundle install
  compiles wasmtime-rb from source with the wrong linker; darwin cc
  wrappers hit Exec format errors). The action rebuilds rb-sys's
  toolchain image on ghcr.io/rake-compiler/rake-compiler-dock-image:
  1.13.0.rc2 (carries Ruby 4.1.0-preview2, whose RUBY_API_VERSION
  4.1.0+8 is the ABI 8 of 4.1.0 final — the 4.1 binaries it builds load on
  final), relaxes the installed rb_sys gemspec
  to accept it, and resolves the Ruby set through rc2's cross-rubies map
  (`ruby-versions: ${{ env.BUILD_RUBIES }}`). It runs
  `rake native:$RUBY_TARGET gem` without bundler: the Rakefile skips
  bundler/setup when RUBY_TARGET is set and guards its rspec require,
  so rake loads in the bundle-less container. Upstream rake-compiler-dock
  v1.13.0 carries Ruby 4.1.0 final (rake-compiler-dock#222, PR #226): when
  it is released, set RCD_VERSION=1.13.0 in the action (three places) and
  rebuild. Drop the action and go
  back to oxidize-rb/actions/cross-gem once a released rb_sys depends
  on rake-compiler-dock >= 1.13.0.rc2.
- magnus 0.9.4 is vendored (`vendor/magnus`, `VENDOR.md` + `patch_rb_len_t.rb`
  there): it passes `c_long` where Ruby 4.1's C API takes `rb_len_t`
  (int64_t where `long` is 32-bit), so it does not compile for
  x64-mingw-ucrt on 4.1. The vendored copy uses an `rb_len_t` alias at
  those 38 call sites (a no-op on Ruby <= 4.0 and on LP64 platforms);
  `ext/interscript_native/Cargo.toml` depends on the path. The source
  gem ships the vendored tree (`vendor/**/*` in the gemspec); the
  platform gems keep only its LICENSE (`cross_compiling` block in
  rakelib/compile.rake). Back to crates.io once a magnus release carries
  the fix. ruby/setup-ruby has no Windows 4.1 build, so the x64-mingw-ucrt
  smoke has no 4.1 leg; the gem's required_ruby_version is >= 3.3, <
  4.2.dev on every platform.
- windows-gnu native TLS: rustc >= 1.101 compiles `thread_local!` to
  native PE TLS on *-windows-gnu, and since 1.98 Rust declares a tool
  minimum of binutils 2.44 / GCC 14.2 there. The rc2 cross image ships
  xpack mingw-w64-gcc 12.4.0 (binutils 2.42): the x64-mingw-ucrt .so
  builds with it but segfaults at its first thread_local access (parsanol's
  `RandomState` KEYS, reached from `map_dependencies`; 3.9.2's rustc 1.100
  used the TlsAlloc-emulated path and was fine). The cross-gem-rc2 action
  replaces /xpack-mingw with xpack mingw-w64-gcc 15.2.0-2 (GCC 15.2,
  binutils 2.45) for that platform. A Windows segfault at the first engine
  call after a rustc bump is this, not a stack overflow: symbolize the
  C-level backtrace's .so offsets against the built .so (it keeps DWARF).
- Ruby 4.1 and parsanol: parsanol >= 1.8.20.6 pins rb-sys to git rev
  abec4877 (Ruby 4.1 rb_matchext_struct fix); the earlier 1.8.20.2 gem
  cannot build on 4.1. parsanol 1.8.21.6 cross-builds a Ruby 4.1 native
  library into every Linux and macOS platform gem (parsanol#750), so on 4.1
  the Regexp executor and ISC parsing run its native tier with the
  published gem — the suite is 518/0 on 4.1.0 with no source build, and the
  Gemfile no longer forces one. An older parsanol (< 1.8.21.6) runs the FFI
  tier on 4.1: functional (517/518) but a parse error reports the outermost
  sequence instead of the native tier's deepest expected set
  (parsanol#752). parsanol's Windows gems stop at 4.0 (magnus's rb_len_t),
  so Ruby 4.1 on Windows would be its FFI tier.
- wasmtime 50.0.0 on Ruby 4.1 intermittently panics in its trap-handler
  stack (core::ptr::eq(head, self)) when a wasm call runs in a Ractor
  after the main Ractor used the native engine; the wasm Ractor spec
  skips on 4.1.

## Laws

- PRs only, never commit to main. Versions are owner decisions.
- Gem/package versions, dependency floors, and supported platforms are
  owner decisions — findings are input, not authority to change them.
