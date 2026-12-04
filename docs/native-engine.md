# The native engine (`Interscript::NativeEngine`)

The interscript-rs core as a native Ruby extension through the **magnus**
binding (the `ruby/` crate of interscript-rs, interscript/interscript-rs#65).
The same core the wasm module and the C ABI wrap — the owner's decision
(2026-12-04) is that Ruby reaches it natively rather than through wasmtime.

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

## Installing the extension

The engine needs the `interscript-native` gem — the compiled extension.
It is **opt-in and a soft dependency**: `gem install interscript` does not
pull it, and the first use of `Interscript::NativeEngine` names what to
add.

The gem ships as precompiled platform gems (Linux glibc and musl, macOS,
Windows) and as a source gem that compiles the binding with Rust:

```sh
gem install interscript-native
```

Until the first release is tagged (interscript/interscript-rs#66), build it
from an interscript-rs checkout:

```sh
cd interscript-rs
bundle exec rake build
gem install --local pkg/interscript-native-*.gem   # compiles: needs Rust
```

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

## Parity

`spec/native_engine_parity_spec.rb` replays the rs golden capture
(`interscript-rs/tests/golden/isc-wf0.jsonl`): the native engine, the
Regexp executor and the golden must agree byte for byte. `PARITY_FULL=1`
runs all 16,322 rows / 453 maps; the default is the recorded subset. The
examples skip when the extension is not installed or the golden/maps are
absent.
