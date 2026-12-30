# The native engine (`Interscript::NativeEngine`)

The gem's default engine: the interscript-rs core as this gem's own native
extension — a magnus binding (`ext/interscript_native`) over the
`interscript` crate, the same engine the wasm module and the C ABI wrap.
The owner's decisions (2026-12-04, 2026-12-05): Ruby reaches it natively
rather than through wasmtime, and it ships inside this gem. The extension
uses magnus 0.9.5 from crates.io (its `rb_len_t` fix for Ruby 4.1 on
Windows).

## Using it

```ruby
require "interscript"

Interscript.transliterate("iso-rus-Cyrl-Latn-9-2026", "Кириллица")
# => "Kirillica"
```

Nothing to select: an omitted `compiler:` is the native engine, on every
call that takes one (`transliterate`, `load`, `transliterate_file`, the
CLI, the detector).

## Native when it can, the Regexp executor otherwise

A map the engine cannot serve is handed to `Interscript::Interpreter`
automatically — the routing the TypeScript runtime gives its host:

| when | why |
| --- | --- |
| the extension is absent | JRuby and TruffleRuby cannot carry it; `INTERSCRIPT_NATIVE=0` at install time; a checkout that has not run `rake compile` |
| a legacy `.imp` map | the engine runs `.isc` and `.iml` only |
| an ML funcall map | the engine build carries no `ml` feature (rababa / secryst); the Regexp executor's `Interscript::ML` path serves it |
| a name the load path carries in neither direction | `MapNotFoundError` (a reversed map name is served natively — see below) |

Everything else is the engine's, through the binding: `transliterate`,
named stages, `language:` selection (ISC-WF-1 W3), `transliterate_each` /
`each: true`, `reverse: true`, reversed map names, and the detector.

A compiled engine says which of the two serves it:

```ruby
engine = Interscript.load("iso-rus-Cyrl-Latn-9-2026")
engine.native?          # => true
engine.fallback_reason  # => nil — or why the Regexp executor serves it
```

`compiler: Interscript::Interpreter` selects the Regexp executor explicitly.
`Interscript::NativeEngine.strict = true` switches the routing off — what
the engine cannot do then raises — which is how the parity gate runs, so a
fallback cannot pass for native output.

The pure-Ruby executor is now only the fallback for the cases above; its
retirement is a separate decision.

## Installing

The engine ships with the gem:

- **Platform gems** carry it precompiled, one binary per Ruby minor
  (`lib/interscript_native/3.3/`, `/3.4/`, `/4.0/`, `/4.1/`), for Linux
  (glibc and musl), macOS and Windows. `gem install interscript` picks the
  one for your platform and Ruby; `lib/interscript_native.rb` loads the
  binary for the running Ruby. The Linux glibc binaries need glibc 2.34 or
  newer (the cross-build image is Ubuntu 22.04: RHEL 9, Debian 12,
  Ubuntu 22.04+); on an older distribution install the source gem
  (`gem install interscript --platform=ruby`, needs Rust).
- **The source gem** compiles it on install: it needs Rust and the build
  toolchain for a Ruby extension. The engine itself is the `interscript`
  crate from crates.io; RubyGems resolves the `rb_sys` build dependency by
  itself.

Why one binary per Ruby minor: a binary built against Ruby 3.3 loaded on
3.4 but failed on 4.0 (`no implicit conversion of InterscriptNative::Engine
into InterscriptNative::Engine`) — Ruby's stable API does not carry one
binary across that line. rake-compiler stamps each platform gem with the
Ruby range it was built for, so a Ruby it was not built for installs the
source gem instead. A new Ruby minor needs adding to `BUILD_RUBIES` in
`.github/workflows/release.yml` before its users get precompiled gems.

When the engine is skipped (engines that cannot load it,
`INTERSCRIPT_NATIVE=0` at install time), every call runs on the Regexp
executor.

## Building and releasing

- `ext/interscript_native/` — the binding (`src/lib.rs`), its manifest and
  `extconf.rb` (`rb_sys/mkmf`). `PROVENANCE.md` records the engine version.
- `Cargo.toml`, `Cargo.lock` — a workspace holding the extension alone; the
  engine is a cargo dependency. `rakelib/compile.rake` defines the tasks
  the cross build runs (`.github/actions/cross-gem-rcd`, a stand-in for
  `oxidize-rb/actions/cross-gem` until rb_sys ships rake-compiler-dock
  1.13: `rake native:<platform> gem`), `.github/workflows/release.yml`
  cross-builds
  every platform and smoke-tests each gem on its own platform on every Ruby
  it carries — on pull requests, then publishes on a `v*` tag with the
  source gem.
- A source checkout: `bundle install` does not build a project's own
  extension — run `bundle exec rake compile` (into `lib/interscript_native/`).

```sh
bundle exec rake compile              # the engine for the running Ruby
bundle exec rake native:lock_check    # the engine's dependencies, see below
```

## One engine, one dependency set

The engine is a dependency, so the versions of everything it compiles come
from this repository's `Cargo.lock` — a fresh resolve once picked
`parsanol` 1.5.44 against the engine's own 1.5.6, which would have been a
second engine. The lock is seeded from the engine's own lock (`rake
native:lock_seed`), and `rake native:lock_check` — a CI gate — fails when
an engine dependency is not at a version the engine's lock pins.

## What it covers

One process-wide engine (`Interscript::NativeEngine.engine`) holds the
loaded maps; a call is one extension call. The loader finds sources with
`Interscript.locate` and walks each map's dependency closure with the
binding's `map_dependencies` — the engine's own parser helper — so no Ruby
parsing happens on this path.

| surface | binding method |
| --- | --- |
| `transliterate`, `language:`, named stage | `transliterate`, `transliterate_lang`, `transliterate_stage` |
| `transliterate_each` / `each: true` — every to-side `any(...)` alternative in Ruby's enumeration order | `transliterate_each`, `transliterate_each_stage` |
| `call(text, reverse: true)` — the resolved document reversed (`Document#reverse` parity) | `transliterate_reverse`, `transliterate_reverse_stage` |
| reversed map name (`un-ell-Latn-Grek-…`) — the forward closure is loaded and the engine runs it reversed (`DSL.parse` parity; a real map wins over a sibling) | the engine's own reverse-name resolve |
| `Interscript.detect` — candidates loaded into the engine and ranked by Levenshtein, ties by map id | `detect` |
| `"a\|b"` composition — a's main stage, then b's (reversed: b's reversed, then a's) | composed on the Ruby side |

`#map_info` (name, system_code, stages, rulesets, dependencies,
languages, tests), `#stage_names`, `#map_dependencies` and
`#run_map_tests` expose what the engine knows about the loaded map.

`transliterate_each` and `reverse: true` cannot be combined: enumerating the
alternatives of a reversed document raises `Interscript::SystemConversionError`.
`Interscript::Detector` routes through the binding's `detect` when the
native engine is the selected compiler, is loaded, and the distance metric
is its Levenshtein default; a custom `distance_computer` or another
compiler keeps the Ruby loop.

Errors keep the gem's typed hierarchy: `Interscript::MapNotFoundError`,
`Interscript::MapLogicError`, `Interscript::SystemConversionError`.

## Measured (interscript-rs#67 — Apple M1 Max, Ruby 4.0.7, 465 maps, 16,322 golden rows)

| path | corpus load | golden replay | steady RSS | first call, cold |
|---|---|---|---|---|
| native engine (the default) | **21.3 s** | **76 ms** — 215,000 rows/s, byte-exact | 541 MB | **50 ms** |
| wasm engine (deprecated) | 20.6 s | 163 ms — 100,000 rows/s | **442 MB** | 380 ms |
| Regexp executor (`Interscript::Interpreter`) | 170.6 s | 12,857 ms — 1,270 rows/s | 1,064 MB | 133 ms |

Corpus parse is a tie between the two engine paths (both run parsanol).
The native engine replays 2.1× faster than the wasm engine and starts
7.6× faster (wasmtime boots for 330 ms before the first map is read), at
100 MB more steady memory. Against the Regexp executor it loads the
corpus 8× faster, replays 169× faster and holds half the memory.
`var-ara-Arab-Arab-rababa` (an ML funcall map) loads in neither engine —
it is routed to the Regexp executor.

## Ractors

The binding is declared Ractor-safe (`rb_ext_ractor_safe` in the
extension's init) and holds no process-global mutable state.
`Interscript::NativeEngine` keeps the engine in Ractor-local storage: every
Ractor gets its own engine and loaded-map set, load path and parse caches —
the gem-derived lookups (map gems, locations, aliases) are frozen
Ractor-shareable values built on the main Ractor at load. Concurrent
Ractors transliterate independently, through the same public API
(`Ractor#take` on Ruby 3.x, `Ractor#value` on Ruby 4.0+).

The Ruby Interpreter's ISC parser (parsanol) is not Ractor-safe:
`Interscript.parse`, and a map that routes to the Interpreter from an ISC
source (an ML funcall map), raise `Interscript::SystemConversionError` in a
non-main Ractor. Reversed map names, `each:` enumeration and `detect` run
natively and work in a Ractor. Legacy `.imp` maps (Ruby DSL, no parsanol)
run in a Ractor. `spec/interscript/ractor_spec.rb` covers all of this.

On Ruby 3.3 a Ractor cannot autoload or `require`: `require "interscript"`
loads the native extension and resolves the core autoloads (Compiler,
NativeEngine, Interpreter, DSL, Node, Stdlib, Detector, WasmEngine, and
Wasm when wasmtime is installed) on the main Ractor — the ISC parser
subtree, the optional compilers and the ML layer stay lazy. Ruby 3.4+ loads
lazily as usual.

## Notes on the binding, for reviewers

- `unsafe impl Send for Engine` — the engine keeps parsed documents behind
  `Rc`; magnus's typed-data bound requires `Send`, and a Ruby object is only
  reachable with the GVL held, so the impl satisfies the bound without
  permitting cross-thread use. The extension calls `rb_ext_ractor_safe(true)`
  at init: a Ractor's engine lives in Ractor-local storage, so no engine
  object is ever reached from another Ractor (see Ractors above).
- The binding calls the Rust API directly (`interscript_rs::Engine`), not
  the C ABI — same core, two binding layers, no marshalling through bytes.

## Parity

`spec/native_engine_parity_spec.rb` replays the rs golden capture
(`interscript-rs/tests/golden/isc-wf0.jsonl`), strict: the native engine,
the Regexp executor and the golden must agree byte for byte.
`PARITY_FULL=1` runs all 16,322 rows / 453 maps (the nightly
`wasm-parity-full` workflow); the default is the recorded subset (the
`rake.yml` parity job, every pull request). The examples skip when the
engine is not built.
