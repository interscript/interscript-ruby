# The wasm engine (`Interscript::WasmEngine`)

> **Deprecated (interscript-ruby#893).** The gem's native engine
> (`Interscript::NativeEngine`) is the default and made this engine
> redundant: it warns when selected and is removed in the next major
> release. The `.wasm` module stays the artifact for the other hosts
> (Python, Node/browser, the Cloudflare worker).

`Interscript::WasmEngine` runs the [interscript-rs](https://github.com/interscript/interscript-rs)
map engine in-process: the crate's C ABI (`src/capi.rs`) compiled to
WebAssembly (`engine_capi.wasm`, vendored in this gem), embedded through
[wasmtime-rb](https://github.com/bytecodealliance/wasmtime-rb). It is the
same engine the `iscrs` CLI and the npm `@interscript/engine-wasm` package
run — there is no Ruby transliteration logic behind it.

```ruby
require "interscript"

Interscript.transliterate("iso-rus-Cyrl-Latn-9-2026", "Кириллица",
  compiler: Interscript::WasmEngine)   # => "Kirillica"
```

On the CLI: `interscript <file> -s <map> -c Interscript::WasmEngine`.

## Status

Deprecated. The owner's decision (2026-12-04) is that Ruby reaches the same
engine natively; `Interscript::NativeEngine` is the gem's default
(interscript-ruby#893). This engine is kept for the deprecation window and
removed in the next major release — the version is the owner's call.

## What it covers

| | |
| --- | --- |
| `transliterate(map, text)` | `iscrs_transliterate` (stage `main`) |
| `language:` (ISC-WF-1 W3) | `iscrs_transliterate_lang` / `iscrs_transliterate_stage` |
| a named `stage` | `iscrs_transliterate_stage` |
| `each: true` / `transliterate_each` | `iscrs_transliterate_each` — every to-side `any(...)` alternative, in Ruby's enumeration order |
| `reverse: true` | `iscrs_transliterate_reverse` / `iscrs_transliterate_reverse_stage` — the resolved document reversed (`Document#reverse` parity, the `iscrs reverse` mode) |
| a reversed map name (`un-ell-Latn-Grek-…`) | the forward closure loaded by `Interscript::Wasm::Loader`, reversed by the engine (`DSL.parse` parity) |
| `"a\|b"` composition | a's main stage, then b's — as the DSL's virtual map does |
| dependency closures | `Interscript::Wasm::Loader` — see below |
| `map_info`, `stage_names`, `map_dependencies`, `run_map_tests` | the engine's `MapInfo` / `TestReport` JSON |
| `Interscript::WasmEngine.version` | the crate version that built the module |

Not covered: legacy `.imp` maps (the engine runs `.isc` and `.iml` only),
Ruby document nodes, and enumerating the alternatives of a reversed
document (`reverse: true, each: true`).

## How maps reach the engine

Maps are ISC **source text**, read from the map resolution the gem already
has — `Interscript.locate` over the `interscript-maps` gem's load path
(`Interscript.map_locations`; `INTERSCRIPT_STAGING` adds the staging maps).
No map data ships in this gem; the data channel is the `interscript-maps`
gem, which is built from the maps repository's GitHub Release
(`interscript-maps-isc-<version>.tar.gz` + sha256 sidecar).

The closure of a map — every map its `dependency "x"` directives reach,
transitively — is walked **by the engine's own answers**: the loader calls
`iscrs_load_map`, and when a dependency is not loaded the engine names
every one that is missing (`Engine::load_map`, interscript-rs); the loader
resolves each name to a source, loads it the same way, and calls again
until the map loads. Nothing in Ruby parses a map on this path — the
engine parses each source exactly once. A dependency the load path cannot
resolve is `Interscript::MapNotFoundError` naming it; a chain that closes
on itself is `Interscript::MapLogicError` with the chain.

Maps accumulate in one process-wide runtime (`Interscript::WasmEngine.runtime`);
loading an existing name replaces it, so the second call on a map costs no
parse. `Interscript::WasmEngine.reset_runtime!` drops the runtime and every
loaded map with it (after the load path changes at runtime, or in tests).

Errors are the engine's, raised as the Ruby class the Regexp executor uses
for the same condition: `Interscript::MapLogicError` (a missing stage, a
cycle), `Interscript::SystemConversionError` (`unsupported:` constructs),
`Interscript::MapNotFoundError`, `Interscript::Isc::ParseError`.

## The vendored module

`lib/interscript/wasm/engine_capi.wasm` (2 567 593 bytes) is built from
interscript-rs at a pinned commit; `lib/interscript/wasm/PROVENANCE.md`
records the commit, the toolchain, the sha256 and the six-import object the
host must satisfy. `spec/interscript/wasm/provenance_spec.rb` pins the bytes
to that digest; rebuild only from the pinned commit, and treat a bump as an
engine change that needs the full parity suite re-run.

`Interscript::Wasm::Runtime` is the C-ABI host: wasmtime-rb over the module,
the import object (every import the module declares, matched by the stable
part of its name — only `__wbg_getRandomValues` is ever reached, once per
runtime, to seed parsanol's hashers; the host writes a fixed pattern), the
memory contract (`iscrs_alloc` inputs, the 8-byte out cell, `iscrs_free`
once, memory base never cached across calls) and the status codes.

The module compiles with cranelift at `:speed` (the reference host's
setting): a one-time cost of a few seconds per process on a laptop, bought
back on any multi-row run. `Interscript::Wasm::Runtime.new(cranelift_opt_level: :none)`
trades it the other way.

## Packaging: wasmtime-rb

The engine is opt-in, so `wasmtime ~> 50.0` is a **soft dependency**: the
gemspec does not declare it, `gem install interscript` does not bring it
in, and the first use of `Interscript::WasmEngine` names what to add. Add it
to the application's Gemfile:

```
gem "wasmtime", "~> 50.0"
```

(The gemspec declares it only as a development dependency, for the specs.)

wasmtime-rb ships **precompiled** gems (the C extension is already built)
for: `x86_64-linux`, `x86_64-linux-musl`, `aarch64-linux`,
`aarch64-linux-musl`, `arm64-darwin`, `x64-mingw-ucrt`, `aarch64-mingw-ucrt`
(Ruby >= 3.3, < 4.1) — every platform this gem's CI matrix runs on. Bundler
and `gem install` pick the one for the host automatically. Any other
platform (an uncommon Ruby build, a CPU outside that list) falls back to
the `ruby` platform gem, which **builds from source**: it needs the Rust
toolchain (`cargo` on `PATH`) and several minutes. That fallback is the
documented build-from-source path; there is no third option.

A lockfile that must cover several platforms lists them explicitly
(`bundle lock --add-platform x86_64-linux`, …) — see the wasmtime-rb README.
The version is pinned to the 50.x line because wasmtime-rb bumps its major
with every wasmtime release; moving to another line is an owner decision.

## Memory

wasm linear memory never shrinks, and the parse arena scales with the
largest map loaded in the process: roughly 150–250 bytes of linear memory
per byte of the largest map source, plus ~2 MiB (interscript-rs
`tools/wasm/README.md`, "Size budget"). Typical maps (sources under ~40 KiB)
land at 10–55 MiB; the largest corpus map (`acadsin-zho-Hani-Latn-2002`,
839 KiB) needs ~123 MiB on its own. Load the maps a process actually serves.

## Parity

The cross-runtime contract is the interscript-rs golden capture
(`tests/golden/isc-wf0.jsonl`, 16 322 rows / 453 maps, `iscrs capture`).
`spec/wasm_engine_parity_spec.rb` replays it through BOTH engines this gem
carries over the same map sources and requires, per row: wasm === golden,
Regexp === golden, wasm === Regexp.

* `bundle exec rspec` — the recorded subset when the golden is present
  (first 20 rows of each of the 10 parity maps), skipped otherwise;
* the `wasm-parity` job (every PR) — the subset against the golden;
* the `wasm-parity-full` workflow (nightly, `gh workflow run wasm-parity-full.yml`)
  — `PARITY_FULL=1`: every row, every map.

The golden is located as the TypeScript adapter locates it (a sibling
`../interscript-rs` checkout) or through `INTERSCRIPT_GOLDEN`; the maps come
from the `interscript-maps` gem, with `INTERSCRIPT_MAPS_PATH` (path-separated
directories) prepending others.

A delta is reported verbatim, map by map, and fails the build; the gate is
never relaxed to let a deprecation through.
