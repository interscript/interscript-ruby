# frozen_string_literal: true

require "yeptris"

# The wasm engine behind the compiler interface. `compiler:
# Interscript::WasmEngine` on `Interscript.transliterate` / `.load` /
# `.transliterate_file` (or `-c Interscript::WasmEngine` on the CLI) runs
# the interscript-rs engine in-process: the vendored `engine_capi.wasm`
# under wasmtime-rb (`Interscript::Wasm`), fed ISC sources by
# `Interscript::Wasm::Loader`. There is no transliteration logic in this
# class — a call is one engine call.
#
#   Interscript.transliterate("iso-rus-Cyrl-Latn-9-2026", "Кириллица",
#     compiler: Interscript::WasmEngine)
#
# Maps accumulate in one runtime per Ractor (loading a name replaces it),
# so the second call on a map costs no parse. Introspection the engine
# exposes rides along: {#map_info}, {#stage_names}, {#run_map_tests}.
class Interscript::WasmEngine < Interscript::Compiler
  include Interscript::LanguageAware

  # The Ractor's runtime: one wasmtime store, one engine handle.
  # Ractor-local storage: a Ractor cannot read a class ivar that holds an
  # unshareable object.
  def self.runtime
    Ractor.current[:interscript_wasm_runtime] ||= Interscript::Wasm::Runtime.new
  end

  # Whether this Ractor has already been told the engine is deprecated.
  def self.deprecation_warned?
    Ractor.current[:interscript_wasm_deprecation_warned] ? true : false
  end

  def self.warn_deprecation
    Ractor.current[:interscript_wasm_deprecation_warned] = true
    warn DEPRECATION
  end

  # Drop this Ractor's runtime (and every loaded map with it). For tests,
  # and after the load path or the map set changes at runtime.
  def self.reset_runtime!
    Ractor.current[:interscript_wasm_runtime]&.close
    Ractor.current[:interscript_wasm_runtime] = nil
  end

  # Deprecated (ruby#893): the native engine is the gem's default, and
  # this engine is removed in the next major release.
  DEPRECATION = "Interscript::WasmEngine is deprecated and is removed in the next major " \
    "release; the gem's native engine (Interscript::NativeEngine) is the default."

  def self.call(map_name)
    warn_deprecation unless deprecation_warned?

    unless String === map_name
      raise Interscript::SystemConversionError,
        "the wasm engine loads ISC sources by map name, not #{map_name.class} nodes"
    end

    new.compile(map_name)
  end

  # Load every map of the closure that is not loaded yet, dependencies
  # first (the Loader asks the engine what each map needs). Names already
  # in the runtime are left as they are.
  def compile(map_name)
    @map_names = map_name.split("|").map(&:strip)
    @runtime = self.class.runtime
    @canonical_names = @map_names.map do |name|
      loaded = Interscript::Wasm::Loader.load_closure(@runtime, name)
      loaded.last || Interscript::Wasm::Loader.canonical_name(name)
    end
    self
  end

  # Transliterate `str` through the map: stage `main` by default, no
  # language selection unless `language:` names one (ISC-WF-1 W3).
  #
  # `reverse: true` runs the resolved document reversed
  # (`Document#reverse` parity — the `iscrs reverse` CLI mode):
  # `iscrs_transliterate_reverse` / `iscrs_transliterate_reverse_stage`.
  #
  # `each: true` (the `transliterate_each` enumeration) yields every
  # result of the to-side `any(...)` alternatives to the block, or
  # returns an Enumerator — Ruby's enumeration order, the first choice
  # varying slowest.
  def call(str, stage = :main, each: false, language: nil, reverse: false, &block)
    if each
      if reverse
        raise Interscript::SystemConversionError,
          "the wasm engine does not enumerate alternatives of a reversed document"
      end
      enum = Enumerator.new { |y| each_output(str, stage, language) { |out| y << out } }
      return block ? enum.each(&block) : enum
    end

    text = utf8(str)
    if @map_names.length == 1
      return reverse_transliterate(@map_names.first, text, stage, language) if reverse

      transliterate(@map_names.first, text, stage, language)
    else
      reverse ? compose_reverse(text, stage) : compose(text, stage)
    end
  end

  # The engine's `MapInfo` of the map (name, systemCode, stages, rulesets,
  # dependencies, languages, tests) as a Hash.
  def map_info
    Yeptris::JSON.load(@runtime.map_info(@canonical_names.last))
  end

  # The stages `transliterate_stage` accepts.
  def stage_names
    map_info["stages"]
  end

  # The dependency documents the engine resolved the map against (the
  # names `iscrs_load_map` required before the map itself).
  def map_dependencies
    map_info["dependencies"]
  end

  # The map's own embedded tests as the engine's `TestReport`.
  def run_map_tests
    Yeptris::JSON.load(@runtime.run_map_tests(@map_names.first))
  end

  # The crate version that built the embedded module.
  def self.version
    runtime.version
  end

  private

  # One map: `iscrs_transliterate` for the `main` stage without a
  # language, `iscrs_transliterate_lang` with one, `iscrs_transliterate_stage`
  # for a named stage.
  def transliterate(name, text, stage, language)
    return @runtime.transliterate(name, text) if stage.to_s == "main" && language.nil?
    return @runtime.transliterate_lang(name, text, language) if stage.to_s == "main"

    @runtime.transliterate_stage(name, stage, text, language: language)
  end

  # "a|b" composes as the DSL does: a virtual map running a's main stage,
  # then b's. The virtual map has no other stage and no `languages`
  # declaration, so a selection is inert on it.
  def compose(text, stage)
    unless stage.to_s == "main"
      raise Interscript::MapLogicError, %(stage "#{stage}" not found in #{@map_names.join("|")})
    end

    @map_names.reduce(text) { |str, name| @runtime.transliterate(name, str) }
  end

  # Each result of a single map, parsed from the JSON array the C ABI
  # returns.
  def each_for(name, text, stage, language)
    Yeptris::JSON.load(@runtime.transliterate_each(name, stage, text, language: language))
  end

  # Each result over a "a|b" composition: the alternatives of a's main
  # stage, each run through b's, in Ruby's product order (a's choice
  # varies slowest). A language selection is inert on the virtual map.
  def each_output(str, stage, language, &block)
    text = utf8(str)
    if @map_names.length == 1
      each_for(@map_names.first, text, stage, language).each(&block)
    else
      unless stage.to_s == "main"
        raise Interscript::MapLogicError, %(stage "#{stage}" not found in #{@map_names.join("|")})
      end

      @map_names.reduce([text]) do |results, name|
        results.flat_map { |result| each_for(name, result, "main", nil) }
      end.each(&block)
    end
  end

  # One map's document REVERSED: `iscrs_transliterate_reverse` for the
  # `main` stage without a language, `iscrs_transliterate_reverse_stage`
  # otherwise.
  def reverse_transliterate(name, text, stage, language)
    return @runtime.transliterate_reverse(name, text) if stage.to_s == "main" && language.nil?

    @runtime.transliterate_reverse_stage(name, stage, text, language: language)
  end

  # "a|b" reversed: the virtual document runs the reversed documents in
  # reverse order (Document#reverse parity); a selection is inert on it.
  def compose_reverse(text, stage)
    unless stage.to_s == "main"
      raise Interscript::MapLogicError, %(stage "#{stage}" not found in #{@map_names.join("|")})
    end

    @map_names.reverse.reduce(text) { |str, name| @runtime.transliterate_reverse(name, str) }
  end

  # Strings cross the boundary as UTF-8. A binary string is passed as its
  # bytes (the engine replaces invalid sequences with U+FFFD, as the JS
  # facade's TextEncoder does); any other encoding is transcoded.
  def utf8(str)
    encoding = str.encoding
    return str if encoding == Encoding::UTF_8 || encoding == Encoding::ASCII_8BIT

    str.encode(Encoding::UTF_8)
  end
end
