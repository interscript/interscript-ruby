module Interscript
  # Autoload all internal library code. No require_relative or internal
  # require calls — everything loads lazily via autoload (OCP: adding a
  # new child module = adding one autoload line here).
  autoload :VERSION, "interscript/version"
  autoload :Stdlib, "interscript/stdlib"
  autoload :Compiler, "interscript/compiler"
  autoload :Interpreter, "interscript/interpreter"
  autoload :DSL, "interscript/dsl"
  autoload :Node, "interscript/node"
  autoload :Detector, "interscript/detector"
  autoload :Isc, "interscript/isc"
  autoload :ML, "interscript/ml"
  autoload :Wasm, "interscript/wasm"
  autoload :WasmEngine, "interscript/wasm_engine"
  autoload :NativeEngine, "interscript/native_engine"

  # An error caused by a lack of some map
  class MapNotFoundError < StandardError; end
  # An error caused by a missing dependency
  class ExternalUtilError < StandardError; end
  # An error caused by a particular compiler
  class SystemConversionError < StandardError; end
  # An error caused by an incorrect map implementation
  class MapLogicError < StandardError; end
  # Marker for engines that honour the ISC-WF-1 W3 `language:` selection
  # of Interscript.transliterate (the NativeEngine, the Interpreter and the
  # deprecated WasmEngine).
  module LanguageAware; end

  class << self
    # Per-Ractor memoisation for values a Ractor cannot share: a Ractor
    # cannot read a module ivar that holds an unshareable object
    # (Ractor::IsolationError), so each Ractor keeps its own in Ractor-local
    # storage (the main Ractor included). The native engine and the parse
    # caches live here.
    def ractor_local(key)
      value = Ractor.current[key]
      return value unless value.nil?

      Ractor.current[key] = yield
    end
    private :ractor_local

    # The gem-derived lookups (map gems, locations, aliases) are computed
    # once on the main Ractor and frozen Ractor-shareable: a Ractor cannot
    # call into rubygems (Gem::Specification memoises in class ivars), but
    # it can read a frozen shared value. They are built eagerly at the
    # bottom of this file, before any Ractor can exist.
    def load_path
      ractor_local(:interscript_load_path) { [".", *Interscript.map_locations] }
    end

    def locate map_name
      map_name = map_aliases[map_name] if map_aliases.include? map_name

      load_path.each do |i|
        # isc: new ISC format, iml: library, imp: legacy Ruby DSL
        ["isc", "iml", "imp"].each do |ext|
          f = File.expand_path("#{map_name}.#{ext}", i)
          return f if File.exist?(f)
        end
      end
      raise MapNotFoundError, "Couldn't locate #{map_name}"
    end

    def parse(map_name)
      Interscript::DSL.parse(map_name)
    end

    # The engine an omitted `compiler:` selects: the native engine, which
    # hands a map to the Regexp executor (Interscript::Interpreter) when it
    # cannot serve it — see Interscript::NativeEngine.
    def default_compiler
      Interscript::NativeEngine
    end

    def load(system_code, maps = {}, compiler: default_compiler)
      maps[[system_code, compiler.name]] ||= compiler.call(system_code)
    end

    # Transliterates the string.
    #
    # ISC-WF-1 W3: `language:` selects one of the map's declared
    # `languages`, activating the matching `when`-guarded rules. A
    # selection outside the declaration (or no selection) leaves every
    # guard inert (spec §5.1).
    def transliterate(system_code, string, maps = {}, compiler: default_compiler, language: nil)
      compiled = load(system_code, maps, compiler: compiler)
      if language.nil?
        compiled.call(string)
      elsif compiled.is_a?(Interscript::LanguageAware)
        compiled.call(string, language: language)
      else
        raise ArgumentError,
          "language selection is only supported by engines that include Interscript::LanguageAware, not #{compiler}"
      end
    end

    # Gives each possible value of the transliteration.
    def transliterate_each(system_code, string, maps = {}, compiler: default_compiler, &block)
      load(system_code, maps, compiler: compiler).call(string, each: true, &block)
    end

    def transliterate_file(system_code, input_file, output_file, maps = {}, compiler: default_compiler)
      input = File.read(input_file)
      output = transliterate(system_code, input, maps, compiler: compiler)

      File.open(output_file, "w") do |f|
        f.puts(output)
      end

      puts "Output written to: #{output_file}"
      output_file
    end

    # Detects the transliteration that gives the most close approximation
    # of transliterating source into destination.
    #
    # Set multiple: true to get a full report.
    def detect(source, destination, **kwargs)
      detector = Detector.new
      detector.set_from_kwargs(**kwargs)
      detector.call(source, destination)
    end

    # Locate the interscript-maps registry yaml(s) across installed gems.
    #
    # rubygems 4 removed StubSpecification#files, which
    # Gem.find_latest_files relies on, so the fast path can raise there;
    # the fallback globs the interscript-maps gems directly (there are
    # only ever one or two of them, so this stays cheap).
    def locate_map_gems_yaml
      found = begin
        Gem.find_latest_files("interscript-maps.yaml")
      rescue
        nil
      end
      return found if found.is_a?(Array) && found.any?

      Gem::Specification.latest_specs
        .select { |spec| spec.name == "interscript-maps" }
        .flat_map { |spec| Dir.glob(File.join(spec.full_gem_path, "**", "interscript-maps.yaml")) }
        .uniq
    end

    # The registry data behind one map-gem yaml path: the JSON projection
    # beside it when present (the maps gem ships `interscript-maps.json`
    # next to `interscript-maps.yaml`), else the YAML itself. JSON's C
    # extension loads for free; psych costs ~150 ms at require time — the
    # dominant share of this gem's cold start.
    def map_gems_data(yaml_path)
      json_path = yaml_path.sub(/\.yaml\z/, ".json")
      if File.file?(json_path)
        require "json"
        JSON.parse(File.read(json_path))
      else
        require "yaml"
        YAML.load_file(yaml_path)
      end
    end

    def map_gems
      @map_gems ||= Ractor.make_shareable(
        locate_map_gems_yaml.map do |i|
          [i, map_gems_data(i)]
        end.to_h
      )
    end

    def map_locations
      @map_locations ||= Ractor.make_shareable(
        map_gems.map do |i, v|
          paths = v["paths"].dup
          paths += v["staging"] if ENV["INTERSCRIPT_STAGING"] && v["staging"]

          paths.map do |j|
            File.expand_path(j, File.dirname(i))
          end
        end.flatten
      )
    end

    def secryst_index_locations
      @secryst_index_locations ||= Ractor.make_shareable(
        map_gems.map do |i, v|
          v["secryst-models"]
        end.compact.flatten
      )
    end

    def rababa_configs
      @rababa_configs ||= Ractor.make_shareable(
        map_gems.map do |i, v|
          v["rababa-configs"]
        end.compact.inject({}) do |a, b|
          a.merge(b)
        end
      )
    end

    # This code is borrowed from Secryst and should end up in Rababa, but for now,
    # let's keep it here.
    def rababa_provision(model_name, model_uri)
      require "fileutils"
      require "open-uri"

      # We provision the environment in the following way:
      # First, we try the RABABA_DATA environment variable. If that's available,
      # we use it to store the Rababa data we need. Otherwise, we try the following
      # paths:

      possible_paths = [
        "/var/lib/rababa",
        "/usr/local/share/rababa",
        "/usr/share/rababa",
        File.join(Dir.home, ".local/share/rababa")
      ]

      # We find the first writable path

      write_path = nil

      ([ENV["RABABA_DATA"]] + possible_paths).compact.each do |path|
        FileUtils.mkdir_p(path)
        write_path = path
        break
      rescue
      end

      raise ExternalUtilError, "Can't find a writable path for Rababa. Consider setting a RABABA_DATA environment variable" unless write_path

      model_path = "#{write_path}/model-#{model_name}.onnx"

      # Redownload every hour
      unless File.exist?(model_path) && File.mtime(model_path) + 3600 >= Time.now
        # standard:disable Security/Open (fetches a fixed interscript-hosted model URI, not user input)
        data = URI.open(model_uri, encoding: "BINARY").read
        # standard:enable Security/Open
        File.binwrite(model_path, data)
      end
      model_path
    end

    def map_aliases
      @map_aliases ||= Ractor.make_shareable(
        {}.tap do |aliases|
          map_gems.each do |i, v|
            (v["aliases"] || {}).each do |code, value|
              value.each do |al, map|
                aliases[al] = map["alias_to"]
              end
            end
          end
        end
      )
    end

    # List all possible maps to use
    def maps(basename: true, load_path: false, select: "*", libraries: false)
      paths = load_path ? Interscript.load_path : Interscript.map_locations
      # isc: the ISC corpus (systems and libraries), imp: legacy Ruby
      # DSL systems, iml: legacy library format. ISC wins when a name
      # exists in both.
      exts = libraries ? %w[isc iml] : %w[isc imp]

      files = paths.flat_map { |i| exts.flat_map { |ext| Dir["#{i}/#{select}.#{ext}"] } }
      # The maps corpus keeps dependency libraries in a libs/ directory;
      # only the libraries: query sees them.
      libs, systems = files.partition { |j| j.include?("/libs/") }
      picked = (libraries ? libs : systems)
        .group_by { |j| File.basename(j, ".*") }
        .values
        .map(&:first)
        .sort

      basename ? picked.map { |j| File.basename(j, ".*") } : picked
    end

    # The host platform name (`Gem::Platform.local.os`) used by the `skip`
    # directive. Built on the main Ractor at load (see the bottom of this
    # file) and frozen: Gem::Platform.local memoises in a class ivar a
    # Ractor cannot read.
    def platform_os
      @platform_os ||= Gem::Platform.local.os.freeze
    end

    # Removes the excluded maps for a given compiler and RUBY_PLATFORM.
    # To be used by tests
    # and builders. It uses the `skip` directive in interscript-maps.yaml
    def exclude_maps(maps, compiler:, platform: true)
      map_gems.each do |i, v|
        [compiler.name, (platform_os if platform)].compact.each do |name|
          skips = v.dig("skip", name) || []
          skips.each do |skip|
            skip_re = /#{Regexp.escape(skip).gsub("\\*", ".*?")}/
            maps = maps.grep_v(skip_re)
          end
        end
      end
      maps
    end
  end
end

# Build and Ractor-share the gem-derived lookups now, on the main Ractor,
# while rubygems is usable: a Ractor cannot call into rubygems
# (Gem::Specification memoises in class ivars), so every Ractor reads
# these frozen shared values afterwards.
if defined?(Gem::Specification)
  Interscript.map_gems
  Interscript.map_locations
  Interscript.secryst_index_locations
  Interscript.rababa_configs
  Interscript.map_aliases
  Interscript.platform_os
end

# Load the native extension now, on the main Ractor — the gem's default
# engine. A Ractor on Ruby 3.3 cannot load it itself; once loaded, every
# Ractor sees it through the InterscriptNative constant.
Interscript::NativeEngine.available?

# Ruby 3.3 cannot autoload (or require) from a non-main Ractor. Resolve the
# core autoloads a Ractor may reach here, on the main Ractor. The ISC
# parser subtree stays lazy (a Ractor refuses its parse, and loading it
# costs seconds) and the opt-in ML layer is not preloaded.
if RUBY_VERSION.start_with?("3.3.")
  preload = lambda do |mod|
    return unless mod.is_a?(Module)

    mod.constants(false).each do |name|
      next unless mod.autoload?(name)

      preload.call(mod.const_get(name))
    end
  end

  # Compiler::Javascript/Python/Ruby/JsonIR are optional (mini_racer,
  # pycall): resolve Compiler alone, never its children.
  Interscript.const_get(:Compiler)

  %i[NativeEngine Interpreter DSL Node Stdlib Detector].each do |name|
    preload.call(Interscript.const_get(name))
  end

  # The wasm engine (WasmEngine + Wasm) is opt-in: it needs wasmtime and
  # yeptris. Preload it only when its runtime is present — without
  # wasmtime there is nothing a Ractor could call, and loading it on
  # musl would require the (gnu-resolved) yeptris gem at require time.
  begin
    require "wasmtime"
    preload.call(Interscript.const_get(:WasmEngine))
    preload.call(Interscript.const_get(:Wasm))
  rescue LoadError
    # the wasm engine is opt-in and needs wasmtime; nothing to preload
  end
end
