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

    summary = maps.filter_map do |map|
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

    if @multiple
      summary.to_h
    else
      summary.first.first
    end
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
