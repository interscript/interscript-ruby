# The native engine (`Interscript::NativeEngine`)

The interscript-rs core as this gem's own native extension: a magnus
binding (`ext/interscript_native`) over the `interscript` crate, the same
engine the wasm module and the C ABI wrap. The owner's decision (2026-12-04)
is that Ruby reaches it natively rather than through wasmtime; (2026-12-05)
that it ships inside this gem — there is no separate gem.

## Using it

```ruby
require "interscript"

Interscript.transliterate("iso-rus-Cyrl-Latn-9-2026", "Кириллица",
  compiler: Interscript::NativeEngine)   # => "Kirillica"
```

or on the CLI with `-c Interscript::NativeEngine`. `compiler:
Interscript::NativeEngine` selects it on `transliterate`, `load`,
`transliterate_file` and `detect`, exactly like the wasm engine. The
default engine is unchanged in this release (the flip is ruby#893).

## Installing

The engine ships with the gem:

- **Platform gems** carry it precompiled, one binary per Ruby minor
  (`lib/interscript_native/3.3/`, `/3.4/`, `/4.0/`), for Linux (glibc and
  musl), macOS and Windows. `gem install interscript` picks the one for
  your platform and Ruby; `lib/interscript_native.rb` loads the binary for
  the running Ruby.
- **The source gem** compiles it on install: it needs Rust, `git` (the
  engine is fetched at the commit `ext/interscript_native/PROVENANCE.md`
  pins), and the build toolchain for a Ruby extension. RubyGems resolves
  the `rb_sys` build dependency by itself.

Why one binary per Ruby minor: a binary built against Ruby 3.3 loaded on
3.4 but failed on 4.0 (`no implicit conversion of InterscriptNative::Engine
into InterscriptNative::Engine`) — Ruby's stable API does not carry one
binary across that line. rake-compiler stamps each platform gem with the
Ruby range it was built for, so a Ruby it was not built for installs the
source gem instead. A new Ruby minor needs adding to `BUILD_RUBIES` in
`.github/workflows/release.yml` before its users get precompiled gems.

The engine is skipped on engines that cannot load it (JRuby, TruffleRuby)
and when `INTERSCRIPT_NATIVE=0` is set at install time: the gem installs
without it, `Interscript::NativeEngine` raises a `LoadError` that says so,
and the Regexp executor serves every call.

## Building and releasing

- `ext/interscript_native/` — the binding (`src/lib.rs`), its manifest and
  `extconf.rb` (`rb_sys/mkmf`). `PROVENANCE.md` records the engine commit.
- `Cargo.toml`, `Cargo.lock` — a workspace holding the extension alone; the
  engine is a cargo dependency. `rakelib/compile.rake` defines the tasks
  the cross build runs (`oxidize-rb/actions/cross-gem`: `rake
  native:<platform> gem`), `.github/workflows/release.yml` cross-builds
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
second engine. The lock is seeded from the engine's own lock at the pinned
commit (`rake native:lock_seed`), and `rake native:lock_check` — a CI gate
— fails when the engine's runtime dependencies are not the versions the
engine's lock builds.

## What it covers

One process-wide engine (`Interscript::NativeEngine.engine`) holds the
loaded maps; a call is one extension call. The loader finds sources with
`Interscript.locate` and walks each map's dependency closure with the
binding's `map_dependencies` — the engine's own parser helper — so no Ruby
parsing happens on this path.

`#map_info` (name, system_code, stages, rulesets, dependencies,
languages, tests), `#stage_names`, `#map_dependencies` and
`#run_map_tests` expose what the engine knows about the loaded map.
`each: true` (enumerating alternatives) is not an engine surface.

Errors keep the gem's typed hierarchy: `Interscript::MapNotFoundError`,
`Interscript::MapLogicError`, `Interscript::SystemConversionError`.

## Measured (interscript-rs#67 — Apple M1 Max, Ruby 4.0.7, 465 maps, 16,322 golden rows)

| path | corpus load | golden replay | steady RSS | first call, cold |
|---|---|---|---|---|
| native (magnus) | **21.3 s** | **76 ms** — 215,000 rows/s, byte-exact | 541 MB | **50 ms** |
| wasm engine (opt-in) | 20.6 s | 163 ms — 100,000 rows/s | **442 MB** | 380 ms |
| Regexp executor (the default) | 170.6 s | 12,857 ms — 1,270 rows/s | 1,064 MB | 133 ms |

Corpus parse is a tie between the two engine paths (both run parsanol).
The native engine replays 2.1× faster than the wasm engine and starts
7.6× faster (wasmtime boots for 330 ms before the first map is read), at
100 MB more steady memory. Against the Regexp executor it loads the
corpus 8× faster, replays 169× faster and holds half the memory.
`var-ara-Arab-Arab-rababa` (an ML funcall map) loads in neither engine —
it stays on the Regexp executor.

## Notes on the binding, for reviewers

- `unsafe impl Send for Engine` — the engine keeps parsed documents behind
  `Rc`; magnus's typed-data bound requires `Send`, and a Ruby object is only
  reachable with the GVL held, so the impl satisfies the bound without
  permitting cross-thread use.
- The binding calls the Rust API directly (`interscript_rs::Engine`), not
  the C ABI — same core, two binding layers, no marshalling through bytes.

## Parity

`spec/native_engine_parity_spec.rb` replays the rs golden capture
(`interscript-rs/tests/golden/isc-wf0.jsonl`): the native engine, the
Regexp executor and the golden must agree byte for byte. `PARITY_FULL=1`
runs all 16,322 rows / 453 maps (the nightly `wasm-parity-full` workflow);
the default is the recorded subset (the `rake.yml` parity job, every pull
request). The examples skip when the engine is not built.
