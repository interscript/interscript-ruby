# frozen_string_literal: true

# Map resolution for the wasm engine: names to ISC SOURCE texts over the
# map resolution the gem already has — `Interscript.locate` over the
# interscript-maps gem's load path (`Interscript.map_locations`). The
# engine parses the sources; this class only finds them. No wasm, and no
# Ruby parsing: the engine is asked what a map needs, and names every
# dependency it is missing (the `iscrs_load_map` contract), so the host
# never re-implements the grammar to walk a closure.
module Interscript::Wasm::Loader
  # Load `map_name` and its transitive dependencies into `runtime`,
  # dependencies first. Names already loaded are left as they are.
  # Returns the names in load order (dependencies first, `map_name` last).
  #
  #   runtime.load_map("bgnpcgn-ukr-Cyrl-Latn-2019", source)
  #   # => the engine: needs "un-ukr-Cyrl-Latn-2012" first
  #   runtime.load_map("un-ukr-Cyrl-Latn-2012", source)
  #   # => the engine: needs "ua-ukr-Cyrl-Latn-2010" first ...
  #
  # A dependency the load path cannot resolve is `Interscript::MapNotFoundError`
  # naming it; a chain that closes on itself is a `MapLogicError` with the
  # chain.
  def self.load_closure(runtime, map_name, chain = [])
    return [] if runtime.has_map?(map_name)

    if chain.include?(map_name)
      raise Interscript::MapLogicError, "dependency cycle: #{(chain + [map_name]).join(" -> ")}"
    end

    loaded = []
    loop do
      missing = runtime.load_map(map_name, source(map_name))
      break if missing.nil?

      missing.each do |dependency|
        loaded.concat(load_closure(runtime, dependency, chain + [map_name]))
      end
    end
    loaded << map_name
  end

  # The ISC source of a map on the load path.
  def self.source(map_name)
    File.read(locate(map_name), encoding: "UTF-8")
  end

  # `Interscript.locate` (load path + map aliases), minus what the engine
  # cannot run: the legacy Ruby-DSL `.imp` maps.
  def self.locate(map_name)
    path = Interscript.locate(map_name)
    if path.end_with?(".imp")
      raise Interscript::SystemConversionError,
        "#{map_name} is a legacy .imp map (Ruby DSL); the wasm engine runs .isc and .iml only"
    end
    path
  end
end
