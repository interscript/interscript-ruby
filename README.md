image:https://github.com/interscript/interscript-ruby/actions/workflows/rake.yml/badge.svg["CI status", link="https://github.com/interscript/interscript-ruby/actions/workflows/rake.yml"]

# Interscript (Ruby)

The Ruby runtime for https://www.interscript.org[Interscript] —
interoperable script conversion systems. Interscript turns the world's
transliteration standards from paper tables into executable, verifiable
software: authority schemes (BGN/PCGN, ISO, UN/UNGEGN, ALA-LC, ICAO,
ODNI, ...) are encoded once in the ISC language, every runtime produces
provably identical output, and neural models ship under the same proof
regime — pinned artifacts, sha256 verification, frozen conformance
vectors.

== Install

[source,sh]
----
gem install interscript
----

The gem carries its engine. It is precompiled for the common platforms
(x86_64-linux, x86_64-linux-musl, aarch64-linux, aarch64-linux-musl,
arm64-darwin, x86_64-darwin, x64-mingw-ucrt; one binary per Ruby minor,
3.3 / 3.4 / 4.0 / 4.1); elsewhere it builds from
source and needs `cargo`. The Linux glibc platform gems need glibc 2.34 or
newer (RHEL 9, Debian 12, Ubuntu 22.04+); on an older distribution install
the source gem: `gem install interscript --platform=ruby`.
Details: link:docs/native-engine.md[docs/native-engine.md].

On Ruby 4.1, parsanol 1.8.21.6 or newer carries the Ruby 4.1 native library
that the Regexp executor and the ISC parser use (`gem install parsanol`
resolves to it); an older parsanol runs its FFI tier on 4.1.

== Transliterate

[source,sh]
----
interscript -s odni-ara-Arab-Latn-2015 ara-Arab.txt -o out.txt
----

[source,ruby]
----
require "interscript"

Interscript.transliterate("odni-rus-Cyrl-Latn-2015", "привет")
# => "privet"
----

== Engines

`Interscript.transliterate` runs the native engine by default
(`Interscript::NativeEngine`): the
https://github.com/interscript/interscript-rs[interscript-rs] map engine as
this gem's own extension, built with magnus — the same engine behind
`iscrs` and the npm package, with no Ruby transliteration logic of its own.
It loads the corpus 8x faster than the Regexp executor and replays the
golden capture 169x faster at half the memory.

[source,ruby]
----
Interscript.transliterate("iso-rus-Cyrl-Latn-9-2026", "Кириллица")
# => "Kirillica"
----

A map the engine cannot serve is handed to the Regexp executor
(`Interscript::Interpreter`) automatically — a legacy `.imp` map, an ML
funcall map (rababa / secryst) — and so is everything when the extension is
absent (JRuby, TruffleRuby). Everything else — named stages, `language:`,
`each:` enumeration, `reverse: true`, reversed map names and `detect` —
runs natively. `compiler: Interscript::Interpreter` selects the Regexp
executor explicitly. Details: link:docs/native-engine.md[docs/native-engine.md].

`Interscript::WasmEngine` — the same engine as WebAssembly, under
wasmtime-rb — is deprecated: the native engine made it redundant. It warns
when selected and is removed in the next major release. Details:
link:docs/wasm-engine.md[docs/wasm-engine.md].

== Ractors

The gem works in Ractors where its engines do. The native extension
declares itself Ractor-safe and every Ractor gets its own engine, load path
and parse caches (the gem-derived map-gem lookups are frozen and shared),
so several Ractors can transliterate concurrently:

[source,ruby]
----
ractors = ["Антон", "Кириллица"].map do |text|
  Ractor.new(text) { |t| Interscript.transliterate("bgnpcgn-ukr-Cyrl-Latn-2019", t) }
end
# Ruby 4.0+: ractor.value; Ruby 3.x: ractor.take
----

The Ruby Interpreter's ISC parser (parsanol) is not Ractor-safe:
`Interscript.parse`, or a map that routes to the Interpreter from an ISC
source (an ML funcall), in a non-main Ractor raises
`Interscript::SystemConversionError` naming the limit. Reversed map names,
`transliterate_each` and `detect` run natively in a Ractor. Legacy `.imp`
maps (Ruby DSL, no parsanol) run in a Ractor. On Ruby 3.3, where a Ractor
cannot autoload or `require`, requiring `interscript` loads the native
extension and the core code on the main Ractor; Ruby 3.4+ loads lazily.

== Workflow extension (ISC-WF-1)

Maps can reuse rule blocks and condition rows on a language. A
`ruleset` is spliced at a `use` position (recursively, across
declared dependencies); `use ... override { ... }` replaces rows on
byte-exact from-equality; a `languages` declaration plus `when`
guards let the caller select a language per call — guards are inert
without a selection:

[source,ruby]
----
# alalc-tha and bgnpcgn-tha share their leading-vowel machinery
# through libs/thai-latn.isc — one ruleset, per-map overrides
Interscript.transliterate("bgnpcgn-tha-Thai-Latn-2002", "กรุงเทพ")

# language conditioning: select one of the map's declared languages;
# guards are inert when no (or an undeclared) language is passed
Interscript.transliterate("some-map-id", "...", {}, language: "kur")
----

The constructs are additive: maps that don't use them transliterate
identically. The corpus adoption so far is the Thai leading-vowel
shared ruleset (W1/W2); W3 conditioning is exercised by the
conformance fixtures. Normative text: interscript/maps
`docs/isc-wf-1.md`.

== Neural models (Interscript::ML)

The gem embeds the IMF v1 model runtime — resolve a model id through
the interscript-models index, verify its sha256, and run ONNX
inference locally:

[source,ruby]
----
require "interscript/ml"

Interscript::ML::Translator.new(model_file: "urd-diac-base-1.0")
  .translate("...")
----

Runtime dependencies (onnxruntime, rubyzip, numo-narray) are optional
and load lazily; a missing gem raises a `LoadError` naming it. The
artifact contract and frozen conformance vectors live in
https://github.com/interscript/interscript-models[interscript-models]
(see its `conformance/CONFORMANCE.md`).

== Map-level ML: `rababa config:` capability matrix

`rababa config: "<key>"` resolves `<key>` in two steps
(interscript-models `SPEC.md` §6):

. a registered `rababa-configs` entry (e.g. `"200"`, from the map gems)
  runs the `rababa` gem's CBHG model as before;
. otherwise a key shaped like an IMF model id (`-`-separated,
  `[A-Za-z0-9._-]`) resolves through the models.yaml index
  (`INTERSCRIPT_ML_INDEX` / `INTERSCRIPT_ML_CACHE`, verified cache hit or
  sha256-verified download — never a bare URL) and runs the artifact's
  runtime: `kind: plane` zips through the plane K-pass model, IMF v1
  zips through the IMF v1 greedy decode.

Unshaped keys keep the legacy `No rababa config registered under '...'`
error without touching the index. `rababa_reverse` (harakat stripping)
is deterministic and needs no model.

|===
|engine / build | `rababa config: "200"` | `rababa config: "<model-id>"` | `rababa_reverse`

|Ruby Interpreter (the default route for ML funcall maps)
|yes — `rababa` gem (CBHG ONNX)
|yes — `Interscript::ML` (`onnxruntime` + `rubyzip`)
|yes

|Native engine (the gem's extension, built without the engine's `ml` feature)
|`Unsupported` — `Interscript.transliterate` routes the map to the Ruby Interpreter
|`Unsupported` — routed to the Ruby Interpreter the same way
|yes (runs natively)

|WasmEngine (deprecated)
|`Unsupported` — the wasm module has no `ml` feature
|`Unsupported`
|yes

|===

In strict mode (`Interscript::NativeEngine.call`) the funcall maps raise
`Interscript::SystemConversionError` instead of routing. The artifact
contract (SPEC §3) applies to every model id, as for the `Interscript::ML`
entry points.

== The phonological layer

Some transliteration systems need their input vocalized before the map
can apply (undiacritized Arabic, nikud-less Hebrew, unsegmented Thai).
The stdlib ships adapters for this: the `secryst` function dispatches
to a crystal runtime — `pip install secryst`, or `npm i secryst` —
which resolves a model id through the
https://github.com/interscript/interscript-models[models.yaml index]
and runs sha256-verified ONNX inference locally. An engine without a
crystal simply cannot execute maps that declare a vocalization step.

== Development

[source,sh]
----
bundle install
bundle exec rake compile   # the native engine (needs Rust)
bundle exec rake           # spec suite
----

`bundle install` does not build the gem's own extension. Without
`rake compile` the suite still passes — every call falls back to the
Regexp executor — but the native-engine examples skip.
`SKIP_JS=1 SKIP_PYTHON=1` exclude the cross-compiler *execution* specs
(they need the monorepo's sibling js assets); that coverage is owned by
the CI matrix that runs on every push.

== Release

Bump `lib/interscript/version.rb`, then push a `v*` tag: the release
workflow cross-builds a platform gem per platform and smoke-tests each on
its own platform, runs the spec suite, builds the source gem, and publishes
them all through RubyGems.org trusted publishing (OIDC). The
`interscript-maps` dependency is pinned to the published lineage
(`~> 3.0`), not derived from the gem version; the native engine is pinned
to the `interscript` crate (`ext/interscript_native/PROVENANCE.md`).

== Project

Purpose, architecture, and direction: see the
https://github.com/interscript/interscript-models#direction-audit-2026-10[project
direction] and https://github.com/interscript/interscript[the project
monorepo].
