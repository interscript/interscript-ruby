# frozen_string_literal: true

# The native engine: the interscript-rs core as this gem's own extension
# (ext/interscript_native, the magnus binding; interscript-ruby#892), and
# the gem's default engine (ruby#893).
#
#   Interscript.transliterate("iso-rus-Cyrl-Latn-9-2026", "Кириллица")
#   # => "Kirillica"
#
# Native when it can, the Regexp executor (Interscript::Interpreter) when it
# cannot — the routing the TypeScript runtime gives its host:
#
# - the extension is absent: an engine that cannot carry it (JRuby,
#   TruffleRuby), INTERSCRIPT_NATIVE=0 at install time, a checkout that has
#   not run `rake compile`;
# - a map or its dependency closure does not load natively: a legacy .imp
#   map, a construct the core does not cover (an ML funcall).
#
# Everything else is the engine's: transliteration, named stages and
# `language:` selection, `each: true` alternative enumeration, `reverse:
# true`, reversed map names (`Latn-Cyrl` for a `Cyrl-Latn` map, loaded
# through the forward closure and run reversed), and the detector.
#
# A compiled engine tells which of the two serves it (#native?,
# #fallback_reason). `strict` switches the routing off: what the engine
# cannot do raises, so the parity gate cannot be passed by a fallback.
#
# One engine per Ractor holds that Ractor's loaded maps; a call is one
# extension call. There is no transliteration logic in this class — the
# loader only finds sources and walks closures, the engine does the rest.
# The extension declares itself Ractor-safe (ext/interscript_native/src/lib.rs),
# and a Ractor's engine is never shared with another Ractor.
class Interscript::NativeEngine < Interscript::Compiler
  include Interscript::LanguageAware

  # With the routing off, what the engine cannot do raises.
  class << self
    attr_accessor :strict

    # Per-Ractor state lives in Ractor-local storage: a Ractor cannot read
    # a class ivar that holds an unshareable object (Ractor::IsolationError),
    # and an engine belongs to one Ractor at a time.

    # Whether the gem's native engine can be loaded in this process. The
    # extension is loaded on the main Ractor (lib/interscript.rb preloads
    # it at require): a non-main Ractor cannot require on Ruby 3.3, and
    # finds it loaded through the constant.
    def available?
      cached = Ractor.current[:interscript_native_available]
      return cached unless cached.nil?

      Ractor.current[:interscript_native_available] =
        if defined?(InterscriptNative)
          true
        elsif Ractor.current.equal?(Ractor.main)
          begin
            require "interscript_native"
            true
          rescue LoadError
            false
          end
        else
          false
        end
    end

    # The Ractor's engine: one instance per Ractor holds the maps.
    def engine
      Ractor.current[:interscript_native_engine] ||= InterscriptNative::Engine.new
    end

    # Drop this Ractor's engine (and every loaded map with it). For tests,
    # and after the load path or the map set changes at runtime.
    def reset_engine!
      Ractor.current[:interscript_native_engine] = nil
    end

    # The engine crate's version; nil when the extension is absent.
    def version
      InterscriptNative.version if available?
    end

    # Compiler interface: a map NAME (or a "a|b" composition) compiles to an
    # engine over the map's dependency closure. A Ruby document node cannot
    # be loaded — the engine takes ISC source text.
    def call(map_name)
      unless String === map_name
        raise Interscript::SystemConversionError,
          "the native engine loads ISC sources by map name, not #{map_name.class} nodes"
      end

      return new.compile(map_name) if strict

      new.compile_with_routing(map_name)
    end
  end

  # Whether the native engine serves this map (false: the Regexp executor
  # does — see #fallback_reason).
  def native?
    @fallback.nil?
  end

  # Why the Regexp executor serves this map; nil when the engine is native.
  attr_reader :fallback_reason

  # Transliterate `str` through the map: stage `main` by default, no
  # language selection unless `language:` names one (ISC-WF-1 W3).
  #
  # `each: true` yields every result of the to-side `any(...)`
  # alternatives to the block, or returns an Enumerator — Ruby's
  # enumeration order, the first choice varying slowest.
  #
  # `reverse: true` runs the resolved document reversed
  # (`Document#reverse` parity — the `iscrs reverse` mode).
  def call(str, stage = :main, each: false, language: nil, reverse: false, &block)
    return @fallback.call(str, stage, each: each, language: language, &block) if @fallback && !reverse
    return reversed_fallback_call(str, stage, each: each, language: language, &block) if @fallback

    if each
      if reverse
        raise Interscript::SystemConversionError,
          "the native engine does not enumerate alternatives of a reversed document"
      end
      enum = Enumerator.new do |y|
        each_output(str, stage, language) { |out| y << out }
      rescue => e
        # Matched by name, not by a rescue clause's constant: the extension
        # is loaded here, but the convention keeps every boundary uniform.
        raise unless e.class.name.start_with?("InterscriptNative::")

        raise wrap_error(e)
      end
      return block_given? ? enum.each(&block) : enum
    end

    text = utf8(str)
    if @map_names.length == 1
      return reverse_transliterate(@map_names.first, text, stage, language) if reverse

      transliterate(@map_names.first, text, stage, language)
    else
      reverse ? compose_reverse(text, stage) : compose(text, stage)
    end
  rescue => e
    # Matched by name, not by a rescue clause's constant: the extension may
    # be absent, and then the binding's classes do not exist to be named.
    raise unless e.class.name.start_with?("InterscriptNative::")

    raise wrap_error(e)
  end

  # Load every map of the closure that is not loaded yet, dependencies
  # first. The closure is walked with the binding's `map_dependencies`
  # (the engine's own parser helper) — no Ruby parsing, no re-implemented
  # grammar. Returns the canonical name (#canonical_name).
  def compile(map_name)
    @map_names = map_name.split("|").map(&:strip)
    @canonical_names = @map_names.map { |name| load_closure(name) }
    self
  end

  # Native when the map's closure loads, the Regexp executor otherwise.
  # A name the load path cannot resolve in either direction is the Ruby
  # DSL's to reject: its error is the same MapNotFoundError.
  def compile_with_routing(map_name)
    @map_names = map_name.split("|").map(&:strip)

    unless self.class.available?
      fall_back!("the gem's native engine is not loaded in this process")
      return self
    end

    compile(map_name)
    refuse_unsupported_funcall!(@canonical_names.first) if @map_names.length == 1
    self
  rescue Interscript::SystemConversionError, Interscript::MapNotFoundError => e
    fall_back!(e.message)
    self
  end

  # The engine loads a map whose stage calls a funcall this build has no
  # feature for (the gem's engine is built without the ml feature — the
  # rababa map): an empty-input run raises the engine's Unsupported before
  # any model work, and the map is the Regexp executor's, whose rababa
  # adapter serves it. Never consulted in strict mode (which raises).
  def refuse_unsupported_funcall!(map_name)
    return if map_name.include?("|")

    self.class.engine.transliterate(map_name, "")
  rescue => e
    raise unless e.class.name.start_with?("InterscriptNative::")
    raise Interscript::SystemConversionError.new(e.message) if e.message.include?("funcall")
  end

  # The engine's MapInfo of the map (name, system_code, stages, rulesets,
  # dependencies, languages, tests) as a Hash.
  def map_info
    native_only!(:map_info)
    self.class.engine.info(@canonical_names.last)
  end

  # The stages `transliterate_stage` accepts.
  def stage_names
    native_only!(:stage_names)
    self.class.engine.info(@canonical_names.last)["stages"]
  end

  # The dependency documents the engine resolved the map against.
  def map_dependencies
    native_only!(:map_dependencies)
    self.class.engine.info(@canonical_names.last)["dependencies"]
  end

  # The map's own embedded tests as the engine's report
  # ({"passed" => n, "failed" => n, "failures" => [...]}).
  def run_map_tests
    native_only!(:run_map_tests)
    self.class.engine.run_map_tests(@map_names.first)
  end

  private

  # Hand the map to the Regexp executor, and remember why.
  def fall_back!(reason)
    @fallback_reason = reason
    @fallback = Interscript::Interpreter.call(@map_names.join("|"))
  end

  def native_only!(surface)
    return if native?

    raise Interscript::MapLogicError,
      "#{surface} is a native engine surface; #{@map_names.join("|")} is served by " \
      "the Regexp executor (#{fallback_reason})"
  end

  def load_closure(name, chain = [])
    return name if self.class.engine.has_map?(name)

    canonical = canonical_name(name)
    return canonical if self.class.engine.has_map?(canonical)

    if chain.include?(canonical)
      raise Interscript::MapLogicError, "dependency cycle: #{(chain + [canonical]).join(" -> ")}"
    end

    path = Interscript.locate(canonical)
    if path.end_with?(".imp")
      raise Interscript::SystemConversionError,
        "#{canonical} is a legacy .imp map (Ruby DSL); the native engine runs .isc and .iml only"
    end

    source = File.read(path, encoding: "UTF-8")
    deps = begin
      InterscriptNative.map_dependencies(source)
    rescue InterscriptNative::Error
      {} # an unparseable source: let load_map raise with the parse details
    end
    deps.each_key { |dependency| load_closure(dependency, chain + [canonical]) }

    begin
      self.class.engine.load_map(canonical, source)
    rescue InterscriptNative::Error => e
      raise wrap_error(e)
    end
    canonical
  end

  # The name the load path carries the source for: `name` itself, or — when
  # the load path has no such map — its reverse-name sibling, which the
  # engine resolves and runs reversed (`DSL.parse` parity for a reversed map
  # name). A real map wins over a reversed sibling. Raises the original
  # MapNotFoundError when neither spelling is on the load path.
  def canonical_name(name)
    Interscript.locate(name)
    name
  rescue Interscript::MapNotFoundError => e
    reversed = Interscript::Node::Document.reverse_name(name)
    raise e if reversed == name

    begin
      Interscript.locate(reversed)
    rescue Interscript::MapNotFoundError
      raise e
    end
    reversed
  end

  # The binding's typed errors become the gem's. Its messages for the
  # logic/model/io kinds restate the class; the Ruby class says it already.
  def wrap_error(error)
    message = error.message.sub(/\A(map logic|model|io) error: /, "")
    case error
    when InterscriptNative::ParseError, InterscriptNative::UnsupportedError
      Interscript::SystemConversionError.new(message)
    when InterscriptNative::MapNotFoundError
      Interscript::MapNotFoundError.new(message)
    else
      Interscript::MapLogicError.new(message)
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

  # Each result of a single map, in Ruby's enumeration order.
  def each_for(name, text, stage, language)
    engine = self.class.engine
    if stage.to_s == "main" && language.nil?
      engine.transliterate_each(name, text)
    else
      engine.transliterate_each_stage(name, stage.to_s, text, language&.to_s)
    end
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

  # One map's document REVERSED: `reverse_stage` with stage `main` and no
  # language selection, or the named stage.
  def reverse_transliterate(name, text, stage, language)
    engine = self.class.engine
    if stage.to_s == "main" && language.nil?
      engine.transliterate_reverse(name, text)
    else
      engine.transliterate_reverse_stage(name, stage.to_s, text, language&.to_s)
    end
  end

  # "a|b" reversed: the virtual document runs the reversed documents in
  # reverse order (Document#reverse parity); a selection is inert on it.
  def compose_reverse(text, stage)
    unless stage.to_s == "main"
      raise Interscript::MapLogicError, %(stage "#{stage}" not found in #{@map_names.join("|")})
    end

    @map_names.reverse.reduce(text) { |str, name| self.class.engine.transliterate_reverse(name, str) }
  end

  # A fallback map's `reverse: true`: the Ruby document reversed, through
  # the Regexp executor that serves the map (`DSL.parse` composition and
  # reversed-name parity included).
  def reversed_fallback_call(str, stage, each:, language:, &block)
    if each
      raise Interscript::SystemConversionError,
        "the native engine does not enumerate alternatives of a reversed document"
    end

    @reversed_fallback ||= Interscript::Interpreter.call(
      Interscript::DSL.parse(@map_names.join("|")).reverse
    )
    @reversed_fallback.call(str, stage, each: false, language: language, &block)
  end

  # Strings cross the boundary as UTF-8 (the engine replaces invalid
  # sequences with U+FFFD); any other encoding is transcoded.
  def utf8(str)
    encoding = str.encoding
    return str if encoding == Encoding::UTF_8 || encoding == Encoding::ASCII_8BIT

    str.encode(Encoding::UTF_8)
  end
end
