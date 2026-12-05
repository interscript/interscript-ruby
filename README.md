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

The wasm engine is opt-in and needs the `wasmtime` gem, which the gemspec
does not declare: add `gem "wasmtime", "~> 50.0"` to your Gemfile. It is
precompiled for the common platforms (x86_64-linux, x86_64-linux-musl,
aarch64-linux, aarch64-linux-musl, arm64-darwin, x64-mingw-ucrt,
aarch64-mingw-ucrt; Ruby >= 3.3); elsewhere it builds from source and needs
`cargo`. Details: link:docs/wasm-engine.md[docs/wasm-engine.md].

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

== Wasm engine (opt-in)

The https://github.com/interscript/interscript-rs[interscript-rs] map
engine, vendored as WebAssembly and embedded through wasmtime-rb — the
same engine behind `iscrs` and the npm package, with no Ruby
transliteration logic of its own. It is opt-in until the full golden
parity gate is byte-exact (interscript-ruby#886):

[source,ruby]
----
Interscript.transliterate("iso-rus-Cyrl-Latn-9-2026", "Кириллица",
  compiler: Interscript::WasmEngine)
----

Packaging notes, the loader design, memory, and the parity suite:
link:docs/wasm-engine.md[docs/wasm-engine.md].

== Native engine (opt-in)

The same interscript-rs core, reached natively through the
https://github.com/interscript/interscript-rs[extension built with
magnus] (rb-sys) — no WebAssembly layer, one extension call per
operation. Loads the corpus 8x faster than the Regexp executor and
replays the golden capture 169x faster at half the memory; see
link:docs/native-engine.md[docs/native-engine.md]. Opt-in
(interscript-ruby#892). The engine is part of this gem
(`ext/interscript_native`): precompiled in the platform gems for Linux,
macOS and Windows, compiled on a source install — which needs Rust:

[source,ruby]
----
Interscript.transliterate("iso-rus-Cyrl-Latn-9-2026", "Кириллица",
  compiler: Interscript::NativeEngine)
----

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
bundle exec rake   # spec suite
----

`SKIP_JS=1 SKIP_PYTHON=1` exclude the cross-compiler *execution* specs
(they need the monorepo's sibling js assets); that coverage is owned by
the CI matrix that runs on every push.

== Release

Push a `v*` tag: the release workflow runs the spec suite, builds the
gem, and publishes via RubyGems.org trusted publishing (OIDC). The
`interscript-maps` dependency is pinned to the published lineage
(`~> 2.5`), not derived from the gem version.

== Project

Purpose, architecture, and direction: see the
https://github.com/interscript/interscript-models#direction-audit-2026-10[project
direction] and https://github.com/interscript/interscript[the project
monorepo].
