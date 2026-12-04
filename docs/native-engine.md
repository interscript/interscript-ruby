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

Until the platform gems are published (interscript/interscript-rs#66),
build it from the interscript-rs checkout:

```sh
cd interscript-rs/ruby
RUSTFLAGS="-C link-arg=-Wl,-undefined,dynamic_lookup" cargo build --release  # macOS; Linux needs no flag
cp target/release/libinterscript_native.dylib lib/interscript_native.bundle
gem build interscript-native.gemspec && gem install --local ./interscript-native-*.gem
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

## Measured (2026-12-04, Apple M1 Max, the maps benchmark protocol)

| path | corpus load (457 maps) | golden replay (16,322 rows) | steady RSS |
|---|---|---|---|
| native (magnus) | **16.9 s** | **63 ms** — 258,000 rows/s, byte-exact | **539 MB** |
| Regexp executor (the default) | 131.9 s | 6,631 ms | 1,525 MB |
| wasm engine (opt-in) | — | — | — |

The native engine is ~7.8× faster than the Regexp executor on the corpus
and ~100× on replay at a third of the memory. `var-ara-Arab-Arab-rababa`
(an ML funcall map) loads in none of the engine hosts — the host serves it
through the Regexp executor, as with wasm.

## Parity

`spec/native_engine_parity_spec.rb` replays the rs golden capture
(`interscript-rs/tests/golden/isc-wf0.jsonl`): the native engine, the
Regexp executor and the golden must agree byte for byte. `PARITY_FULL=1`
runs all 16,322 rows / 453 maps; the default is the recorded subset. The
examples skip when the extension is not installed or the golden/maps are
absent.
