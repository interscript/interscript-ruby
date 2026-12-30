require "text"

class Interscript::Detector
  attr_accessor :compiler
  attr_accessor :distance_computer
  attr_accessor :map_pattern

  # TODO: use transliterate_each
  attr_accessor :each

  attr_accessor :load_path
  attr_accessor :cache

  # Returns a summary of all detected transliterations
  attr_accessor :multiple

  def initialize
    @compiler = Interscript.default_compiler
    @distance_computer = DistanceComputer::Levenshtein
    @map_pattern = "*"

    @each = false

    @load_path = false
    @cache = CACHE
  end

  def set_from_kwargs(**kwargs)
    kwargs.each do |k, v|
      public_send(:"#{k}=", v)
    end
  end

  def call(source, destination)
    maps = Interscript.maps(select: @map_pattern, load_path: @load_path)
    maps = Interscript.exclude_maps(maps, compiler: self.class)
    maps = Interscript.exclude_maps(maps, compiler: @compiler)

    summary = if native_detect?
      native_summary(maps, source, destination)
    else
      ruby_summary(maps, source, destination)
    end

    if @multiple
      summary.to_h
    else
      summary.first.first
    end
  end

  # The native engine scores the candidates when it is the compiler chosen,
  # is loaded, and the metric is its own (Levenshtein). Another compiler or
  # a custom distance_computer keeps the Ruby loop.
  def native_detect?
    Interscript::NativeEngine.available? &&
      @compiler.equal?(Interscript::NativeEngine) &&
      @distance_computer.equal?(DistanceComputer::Levenshtein)
  end

  # Candidates the engine can serve are loaded natively and ranked by the
  # binding's detector (the engine's Levenshtein, ascending distance, ties
  # by map id); a map it cannot serve (a legacy .imp, an ML funcall) is
  # scored through its Regexp-executor fallback, and a map that fails to
  # load or run is skipped — one bad map must not kill the ranking.
  def native_summary(maps, source, destination)
    native = []
    ranked = {}
    maps.each do |map|
      compiled = begin
        Interscript::NativeEngine.call(map)
      rescue
        next
      end
      if compiled.native?
        native << map
      else
        begin
          ranked[map] = @distance_computer.call(compiled.call(source), destination)
        rescue
          next
        end
      end
    end
    ranked.merge!(Interscript::NativeEngine.engine.detect(source, destination, native))
    ranked.sort_by { |map, distance| [distance, map] }.to_h
  end

  def ruby_summary(maps, source, destination)
    maps.filter_map do |map|
      # A map that fails to load or execute (unsupported constructs,
      # missing dependencies) is skipped, mirroring the TypeScript
      # detector — one bad map must not kill the whole ranking.
      begin
        try_dest = Interscript.transliterate(map, source, compiler: @compiler)
      rescue
        next nil
      end

      [map, try_dest]
    end.map do |map, try_dest|
      dist = @distance_computer.call(try_dest, destination)

      [map, dist]
    end.sort_by(&:last).to_h
  end

  # Frozen: a constant read from a non-main Ractor must be shareable.
  CACHE = {}.freeze

  # A DistanceComputer needs to respond to #call(source, destination).
  # Levenshtein is a module, not a Method object: a Method is not
  # Ractor-shareable, and this constant is read on every Detector.new.
  module DistanceComputer
    module Levenshtein
      def self.call(source, destination)
        Text::Levenshtein.distance(source, destination)
      end
    end
  end
end
