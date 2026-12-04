# frozen_string_literal: true

# The native engine: the interscript-rs core as a Ruby extension through
# the magnus binding (interscript/interscript-rs `ruby/` crate;
# interscript-ruby#892).
#
# Opt-in until the extension gem ships as a release dependency (ruby#893):
#
#   # Gemfile — or build it from interscript/interscript-rs ruby/
#   gem "interscript-native"
#
#   Interscript.transliterate("iso-rus-Cyrl-Latn-9-2026", "Кириллица",
#     compiler: Interscript::NativeEngine)
#
# One process-wide engine holds the loaded maps; a call is one extension
# call. There is no transliteration logic in this class — the loader only
# finds sources and walks closures, the engine does the rest.
begin
  require "interscript_native"
rescue LoadError => e
  raise LoadError,
    "Interscript::NativeEngine needs the interscript-native extension (the " \
    "magnus binding of the interscript-rs core). Install the gem or build it " \
    "from interscript/interscript-rs `ruby/` — see docs/native-engine.md. " \
    "(#{e.message})"
end

class Interscript::NativeEngine < Interscript::Compiler
  include Interscript::LanguageAware

  # The process-wide engine: one instance per process holds the maps.
  def self.engine
    @engine ||= InterscriptNative::Engine.new
  end

  # Drop the process-wide engine (and every loaded map with it). For tests,
  # and after the load path or the map set changes at runtime.
  def self.reset_engine!
    @engine = nil
  end

  # The crate version that built the extension.
  def self.version
    InterscriptNative.version
  end

  # Compiler interface: a map NAME (or a "a|b" composition) compiles to an
  # engine over the map's dependency closure. A Ruby document node cannot
  # be loaded — the engine takes ISC source text.
  def self.call(map_name)
    unless String === map_name
      raise Interscript::SystemConversionError,
        "the native engine loads ISC sources by map name, not #{map_name.class} nodes"
    end

    new.compile(map_name)
  end

  # Load every map of the closure that is not loaded yet, dependencies
  # first. The closure is walked with the binding's `map_dependencies`
  # (the engine's own parser helper) — no Ruby parsing, no re-implemented
  # grammar.
  def compile(map_name)
    @map_names = map_name.split("|").map(&:strip)
    @map_names.each { |name| load_closure(name) }
    self
  end

  # Transliterate `str` through the map: stage `main` by default, no
  # language selection unless `language:` names one (ISC-WF-1 W3).
  #
  # `each: true` (the `transliterate_each` enumeration of alternatives) is
  # not an engine surface: it stays on the Regexp executor.
  def call(str, stage = :main, each: false, language: nil)
    if each
      raise Interscript::SystemConversionError,
        "the native engine does not enumerate alternatives (each:); use Interscript::Interpreter"
    end

    text = utf8(str)
    if @map_names.length == 1
      transliterate(@map_names.first, text, stage, language)
    else
      compose(text, stage)
    end
  end

  # The engine's MapInfo of the map (name, system_code, stages, rulesets,
  # dependencies, languages, tests) as a Hash.
  def map_info
    self.class.engine.info(@map_names.last)
  end

  # The stages `transliterate_stage` accepts.
  def stage_names
    map_info["stages"]
  end

  # The dependency documents the engine resolved the map against.
  def map_dependencies
    map_info["dependencies"]
  end

  # The map's own embedded tests as the engine's report
  # ({"passed" => n, "failed" => n, "failures" => [...]}).
  def run_map_tests
    self.class.engine.run_map_tests(@map_names.first)
  end

  private

  # Load `map_name` and its transitive dependencies, dependencies first.
  def load_closure(name, chain = [])
    return if self.class.engine.has_map?(name)

    if chain.include?(name)
      raise Interscript::MapLogicError, "dependency cycle: #{(chain + [name]).join(" -> ")}"
    end

    path = Interscript.locate(name)
    if path.end_with?(".imp")
      raise Interscript::SystemConversionError,
        "#{name} is a legacy .imp map (Ruby DSL); the native engine runs .isc and .iml only"
    end

    source = File.read(path, encoding: "UTF-8")
    deps = begin
      InterscriptNative.map_dependencies(source)
    rescue InterscriptNative::Error
      {} # an unparseable source: let load_map raise with the parse details
    end
    deps.each_key { |dependency| load_closure(dependency, chain + [name]) }

    begin
      self.class.engine.load_map(name, source)
    rescue InterscriptNative::ParseError, InterscriptNative::UnsupportedError => e
      raise Interscript::SystemConversionError, e.message
    rescue InterscriptNative::MapNotFoundError => e
      raise Interscript::MapNotFoundError, e.message
    rescue InterscriptNative::DependencyCycleError, InterscriptNative::Error => e
      raise Interscript::MapLogicError, e.message
    end
  end

  # One map: the stage and the language selection are one engine call.
  def transliterate(name, text, stage, language)
    engine = self.class.engine
    if stage.to_s == "main" && language.nil?
      engine.transliterate(name, text)
    elsif stage.to_s == "main"
      engine.transliterate_lang(name, text, language.to_s)
    else
      engine.transliterate_stage(name, stage.to_s, text, language&.to_s)
    end
  end

  # "a|b" composes as the DSL does: a virtual map running a's main stage,
  # then b's. The virtual map has no other stage and no `languages`
  # declaration, so a selection is inert on it.
  def compose(text, stage)
    unless stage.to_s == "main"
      raise Interscript::MapLogicError, %(stage "#{stage}" not found in #{@map_names.join("|")})
    end

    @map_names.reduce(text) { |str, name| self.class.engine.transliterate(name, str) }
  end

  # Strings cross the boundary as UTF-8 (the engine replaces invalid
  # sequences with U+FFFD); any other encoding is transcoded.
  def utf8(str)
    encoding = str.encoding
    return str if encoding == Encoding::UTF_8 || encoding == Encoding::ASCII_8BIT

    str.encode(Encoding::UTF_8)
  end
end
