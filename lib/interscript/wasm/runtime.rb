# frozen_string_literal: true

begin
  require "wasmtime"
rescue LoadError => e
  message = "Interscript::WasmEngine needs the wasmtime gem (an opt-in engine, so it is " \
            "not a dependency of interscript). Add `gem \"wasmtime\", \"~> 50.0\"` to your " \
            "Gemfile (or `gem install wasmtime`) — see docs/wasm-engine.md."
  raise LoadError, message, cause: e
end

# The C-ABI host: wasmtime-rb over the vendored `engine_capi.wasm`
# (PROVENANCE.md next to it records the build). One instance is one wasmtime
# store holding one engine handle from `iscrs_engine_new`; every public
# method is one `iscrs_*` export call under the memory contract. There is
# no Interscript logic here — the engine is the module's.
module Interscript::Wasm
  class Runtime
    # The status codes of interscript-rs src/capi.rs.
    OK = 0
    PARTIAL = 1
    INVALID_ARGUMENT = -1
    ENGINE_ERROR = -2
    PANIC = -3

    # The twenty exports of the C ABI.
    EXPORTS = %w[
      iscrs_version
      iscrs_engine_new iscrs_engine_free
      iscrs_alloc iscrs_free
      iscrs_load_bundle iscrs_load_map iscrs_last_load_report
      iscrs_transliterate iscrs_transliterate_lang iscrs_transliterate_stage
      iscrs_transliterate_each
      iscrs_transliterate_reverse iscrs_transliterate_reverse_stage
      iscrs_map_count iscrs_has_map iscrs_map_names iscrs_map_info iscrs_run_map_tests
      iscrs_last_error
    ].freeze

    # How an engine error surfaces in Ruby. interscript-rs formats every
    # error with a kind prefix (src/error.rs, Display); the host reads the
    # text back through `iscrs_last_error` and raises the class the Regexp
    # executor raises for the same condition, with the prefix stripped so
    # the messages compare.
    ERROR_CLASSES = {
      "map logic error: " => "Interscript::MapLogicError",
      "unsupported: " => "Interscript::SystemConversionError",
      "couldn't locate map " => "Interscript::MapNotFoundError",
      "parse failed in " => "Interscript::Isc::ParseError"
    }.freeze

    # `getRandomValues` seeds parsanol's hashers; the engine's outputs do
    # not depend on the bytes (every parity leg in interscript-rs holds
    # that line), so the host writes a fixed pattern instead of reaching
    # for a random source.
    SEED = "\x9E7y\xB9\x7FJ|\x15".b.freeze

    # The imports the module declared — `[module, name]` pairs — every
    # one of which the host defines.
    attr_reader :imports
    # Which imported functions the module reached, and how often. The
    # reference host (tests/wasm_capi.rs) records the same: only
    # `getRandomValues` is ever called from the `iscrs_*` exports.
    attr_reader :import_calls

    # `cranelift_opt_level` defaults to `:speed`, the reference host's
    # configuration: a few seconds of compile, bought back on any
    # multi-row run. `:none` compiles faster and runs slower.
    def initialize(module_path = Interscript::Wasm::MODULE_PATH, cranelift_opt_level: :speed)
      @wasmtime = Wasmtime::Engine.new(cranelift_opt_level: cranelift_opt_level)
      @module = Wasmtime::Module.from_file(@wasmtime, module_path)
      @import_calls = Hash.new(0)
      @imports = @module.imports.map { |imp| [imp["module"], imp["name"]] }.freeze
      @linker = define_imports
      @store = Wasmtime::Store.new(@wasmtime)
      @instance = @linker.instantiate(@store, @module)
      @memory = @instance.export("memory").to_memory
      @funcs = EXPORTS.to_h { |name| [name.to_sym, @instance.export(name).to_func] }
      # The out-parameter cell every string export writes (ptr, len) into:
      # 8 host-owned bytes, reused for the runtime's lifetime.
      @cell = call(:iscrs_alloc, 8)
      # One engine per thread, no re-entrancy (the contract). The GVL
      # serializes MRI; the mutex covers the rest.
      @mutex = Mutex.new
      @handle = call(:iscrs_engine_new)
    end

    # The crate version that built the module (`iscrs_version`).
    def version
      string_export { call(:iscrs_version, @cell, @cell + 4) }
    end

    # The one recoverable outcome of `iscrs_load_map`, in the engine's
    # own words (interscript-rs src/engine.rs, Engine::load_map): the map
    # declares dependencies that are not loaded, every one of them named.
    # Pinned by spec/interscript/wasm/runtime_spec.rb; the module is
    # vendored at a pinned commit (PROVENANCE.md), so the text moves only
    # with a module bump — which re-runs the parity suite.
    MISSING_DEPENDENCIES = /needs dependencies that are not loaded: (.*?)(?: — |\z)/m

    # Load one ISC source under `name` (`iscrs_load_map`). Returns nil when
    # the map loaded; returns the names of its not-yet-loaded dependencies
    # when that is the failure — the Loader loads them and calls again.
    # Any other failure raises.
    def load_map(name, source)
      synchronize do
        rc = with_input(name) do |np, nl|
          with_input(source) { |sp, sl| call(:iscrs_load_map, @handle, np, nl, sp, sl) }
        end
        return nil if rc == OK

        message = raw_last_error
        missing = MISSING_DEPENDENCIES.match(message)
        return missing[1].split(", ") if missing

        raise_engine_error(message)
      end
    end

    # Load a bundle document (`iscrs_load_bundle`): `1` (PARTIAL) when the
    # document was valid but some maps did not build — `last_load_report`
    # says which.
    def load_bundle(json)
      synchronize { check! with_input(json) { |ptr, len| call(:iscrs_load_bundle, @handle, ptr, len) } }
    end

    # The JSON `LoadReport` of the last bundle load; "" when there was none.
    def last_load_report
      string_export { call(:iscrs_last_load_report, @handle, @cell, @cell + 4) }
    end

    # `Interscript.transliterate(map, text)`: stage `main`, no language.
    def transliterate(name, text)
      string_export do
        with_input(name) do |np, nl|
          with_input(text) { |tp, tl| call(:iscrs_transliterate, @handle, np, nl, tp, tl, @cell, @cell + 4) }
        end
      end
    end

    # ISC-WF-1 W3 language selection (`iscrs_transliterate_lang`): a nil
    # language is the null selection — every `when` guard inert.
    def transliterate_lang(name, text, language)
      string_export do
        with_input(name) do |np, nl|
          with_input(text) do |tp, tl|
            with_optional_input(language) do |lp, ll|
              call(:iscrs_transliterate_lang, @handle, np, nl, tp, tl, lp, ll, @cell, @cell + 4)
            end
          end
        end
      end
    end

    # One named stage (`iscrs_transliterate_stage`), optional language.
    def transliterate_stage(name, stage, text, language: nil)
      string_export do
        with_input(name) do |np, nl|
          with_input(stage.to_s) do |sp, sl|
            with_input(text) do |tp, tl|
              with_optional_input(language) do |lp, ll|
                call(:iscrs_transliterate_stage, @handle, np, nl, sp, sl, tp, tl, lp, ll, @cell, @cell + 4)
              end
            end
          end
        end
      end
    end

    # Every result of the to-side `any(...)` alternatives
    # (`iscrs_transliterate_each`), as the JSON array of strings the
    # export returns, in Ruby's enumeration order (the first choice
    # varies slowest). Optional language selection.
    def transliterate_each(name, stage, text, language: nil)
      string_export do
        with_input(name) do |np, nl|
          with_input(stage.to_s) do |sp, sl|
            with_input(text) do |tp, tl|
              with_optional_input(language) do |lp, ll|
                call(:iscrs_transliterate_each, @handle, np, nl, sp, sl, tp, tl, lp, ll, @cell, @cell + 4)
              end
            end
          end
        end
      end
    end

    # The loaded document REVERSED (`iscrs_transliterate_reverse`, stage
    # `main`, no language selection): `Document#reverse` parity, the
    # mode the `iscrs reverse` CLI runs.
    def transliterate_reverse(name, text)
      string_export do
        with_input(name) do |np, nl|
          with_input(text) { |tp, tl| call(:iscrs_transliterate_reverse, @handle, np, nl, tp, tl, @cell, @cell + 4) }
        end
      end
    end

    # One named stage of the document REVERSED
    # (`iscrs_transliterate_reverse_stage`), optional language selection.
    def transliterate_reverse_stage(name, stage, text, language: nil)
      string_export do
        with_input(name) do |np, nl|
          with_input(stage.to_s) do |sp, sl|
            with_input(text) do |tp, tl|
              with_optional_input(language) do |lp, ll|
                call(:iscrs_transliterate_reverse_stage, @handle, np, nl, sp, sl, tp, tl, lp, ll, @cell, @cell + 4)
              end
            end
          end
        end
      end
    end

    # How many maps are loaded (dependencies included).
    def map_count
      synchronize { call(:iscrs_map_count, @handle) }
    end

    def has_map?(name)
      synchronize do
        rc = with_input(name) { |np, nl| call(:iscrs_has_map, @handle, np, nl) }
        raise_engine_error if rc.negative?
        rc == 1
      end
    end

    # JSON: the names of every loaded map.
    def map_names
      string_export { call(:iscrs_map_names, @handle, @cell, @cell + 4) }
    end

    # JSON: the `MapInfo` of a loaded map (the engine's error when not loaded).
    def map_info(name)
      string_export { with_input(name) { |np, nl| call(:iscrs_map_info, @handle, np, nl, @cell, @cell + 4) } }
    end

    # JSON: the map's own embedded tests as a `TestReport`.
    def run_map_tests(name)
      string_export { with_input(name) { |np, nl| call(:iscrs_run_map_tests, @handle, np, nl, @cell, @cell + 4) } }
    end

    # The message of the last failed call on the engine.
    def last_error
      string_export { call(:iscrs_last_error, @handle, @cell, @cell + 4) }
    end

    # Release the engine handle (`iscrs_engine_free`); the runtime is
    # closed afterwards.
    def close
      synchronize do
        call(:iscrs_engine_free, @handle)
        @handle = nil
        nil
      end
    end

    def closed?
      @handle.nil?
    end

    private

    def synchronize(&)
      raise Interscript::Wasm::ClosedError, "the wasm runtime is closed" if @handle.nil?
      @mutex.synchronize(&)
    end

    def call(export, *args)
      @funcs[export].call(*args)
    end

    # A string-returning export under the mutex: the block makes the call
    # (writing `(ptr, len)` into the cell); a failure code raises the
    # engine's message, otherwise the bytes are copied out and the module's
    # buffer released.
    def string_export
      synchronize do
        check! yield
        take_string
      end
    end

    # The input protocol: `iscrs_alloc(len)`, write the UTF-8 bytes, yield
    # `(ptr, len)`, `iscrs_free(ptr, len)` on the way out. A nil/empty
    # input is the null pointer with length zero.
    def with_input(text)
      bytes = text.to_s.b
      return yield(0, 0) if bytes.empty?
      ptr = call(:iscrs_alloc, bytes.bytesize)
      @memory.write(ptr, bytes)
      begin
        yield ptr, bytes.bytesize
      ensure
        call(:iscrs_free, ptr, bytes.bytesize)
      end
    end

    # The optional-language parameter: nil is the null selection.
    def with_optional_input(text)
      text.nil? ? yield(0, 0) : with_input(text.to_s) { |ptr, len| yield ptr, len }
    end

    # The output protocol: read the `(ptr, len)` the last call wrote into
    # `cell` (little-endian u32 pair), copy the bytes out, release the
    # module's buffer once. Memory is re-read after every call — never cached.
    def take_string(cell = @cell)
      ptr, len = @memory.read(cell, 8).unpack("V2")
      return "" if ptr.zero?
      @memory.read(ptr, len).force_encoding(Encoding::UTF_8)
    ensure
      call(:iscrs_free, ptr, len) if ptr&.nonzero?
    end

    # Raise on a failure code; PARTIAL (a tolerated bundle outcome) passes.
    def check!(rc)
      raise_engine_error if rc.negative? || rc == PANIC
      rc
    end

    def raise_engine_error(message = raw_last_error)
      ERROR_CLASSES.each do |prefix, klass|
        next unless message.start_with?(prefix)
        raise Object.const_get(klass), message.delete_prefix(prefix)
      end
      raise Interscript::MapLogicError, message
    end

    # The engine's message for its last failed call — its Display text
    # with the kind prefix of interscript-rs src/error.rs — read without
    # `check!`, so a failure to read it does not recurse.
    def raw_last_error
      rc = call(:iscrs_last_error, @handle, @cell, @cell + 4)
      rc.negative? ? "engine error (code #{rc})" : take_string
    end

    # The import object, exactly (tools/wasm/README.md, "The import object,
    # exactly"): every import the module declares, defined with its
    # declared type, matched by the STABLE part of its name — the
    # `_<hash>` suffix is wasm-bindgen's and moves with its version.
    def define_imports
      linker = Wasmtime::Linker.new(@wasmtime)
      @module.imports.each do |imp|
        type = imp["type"].to_func_type
        name = imp["name"]
        linker.func_new(imp["module"], name, type.params, type.results) do |caller, *args|
          @import_calls[name] += 1
          stub(role(name), caller, args, type.results.length)
        end
      end
      linker
    end

    def role(name)
      if name.include?("getRandomValues") then :random
      elsif name.include?("__wbindgen_throw") then :throw
      elsif name.include?("externref_table_grow") then :table_grow
      else :noop
      end
    end

    # One stub per role. Everything the engine path needs is `random`
    # (parsanol's hasher seeding); the rest are inert for a host that never
    # hands the module a JS value.
    def stub(role, caller, args, result_count)
      case role
      when :random
        # `crypto.getRandomValues(view)`: the last two arguments are
        # (ptr, len) in every wasm-bindgen shape — write `len` bytes at `ptr`.
        ptr, len = args.last(2)
        caller.export("memory").to_memory.write(ptr, (SEED * ((len + SEED.bytesize - 1) / SEED.bytesize)).byteslice(0, len)) if len.positive?
        result_count.zero? ? nil : 0
      when :throw
        ptr, len = args
        message = caller.export("memory").to_memory.read(ptr, len)
        raise Interscript::Wasm::HostError, "wasm-bindgen throw: #{message.force_encoding(Encoding::UTF_8)}"
      when :table_grow
        -1
      else
        result_count.zero? ? nil : 0
      end
    end
  end
end
