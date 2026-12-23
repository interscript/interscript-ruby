# frozen_string_literal: true

# Ractor support: a Ractor transliterates on its own. The native extension
# is declared Ractor-safe (rb_ext_ractor_safe), and every Ractor gets its
# own engine, load path and parse caches — the gem-derived lookups (map
# gems, locations, aliases) are frozen Ractor-shareable values built on the
# main Ractor at load. The Ruby Interpreter's ISC parser (parsanol) is not
# Ractor-safe: asking for it outside the main Ractor raises a named
# Interscript::SystemConversionError. Legacy .imp maps (Ruby DSL, no
# parsanol) run in a Ractor.

require "interscript"
require "tmpdir"

if defined?(Ractor)
  RSpec.describe "Ractors" do
    # Ruby 4.0 renamed Ractor#take to Ractor#value.
    def ractor_value(ractor)
      ractor.respond_to?(:value) ? ractor.value : ractor.take
    end

    describe "the native engine" do
      before do
        skip "the native engine is not built" unless Interscript::NativeEngine.available?
      end

      it "transliterates in a Ractor" do
        out = ractor_value(Ractor.new do
          Interscript.transliterate("bgnpcgn-ukr-Cyrl-Latn-2019", "Антон")
        end)

        expect(out).to eq("Anton")
      end

      it "gives every Ractor its own engine and map set" do
        # The main Ractor's engine has loaded the map ...
        Interscript.transliterate("bgnpcgn-ukr-Cyrl-Latn-2019", "Антон")

        # ... a Ractor's engine starts without it and loads it on demand.
        before_load, after_load = ractor_value(Ractor.new do
          engine = Interscript::NativeEngine.engine
          before = engine.has_map?("bgnpcgn-ukr-Cyrl-Latn-2019")
          Interscript.transliterate("bgnpcgn-ukr-Cyrl-Latn-2019", "Антон")
          [before, engine.has_map?("bgnpcgn-ukr-Cyrl-Latn-2019")]
        end)

        expect(before_load).to be(false)
        expect(after_load).to be(true)
      end

      it "transliterates concurrently in several Ractors" do
        inputs = ["Антон", "нос Бяга БЯГА", "Кириллица", "Привет"]
        expected = inputs.map do |text|
          Interscript.transliterate("bgnpcgn-ukr-Cyrl-Latn-2019", text)
        end

        ractors = inputs.map do |text|
          Ractor.new(text) do |input|
            5.times.map { Interscript.transliterate("bgnpcgn-ukr-Cyrl-Latn-2019", input) }.uniq
          end
        end

        ractors.each_with_index do |ractor, index|
          expect(ractor_value(ractor)).to eq([expected[index]])
        end
      end

      it "keeps the load path per Ractor" do
        first = ractor_value(Ractor.new do
          Interscript.load_path.unshift("/ractor-only")
          Interscript.load_path.first
        end)

        expect(first).to eq("/ractor-only")
        expect(Interscript.load_path).not_to include("/ractor-only")
      end

      it "resolves maps from the shared lookups" do
        located, count = ractor_value(Ractor.new do
          [Interscript.locate("bgnpcgn-ukr-Cyrl-Latn-2019"), Interscript.maps.size]
        end)

        expect(located).to eq(Interscript.locate("bgnpcgn-ukr-Cyrl-Latn-2019"))
        expect(count).to eq(Interscript.maps.size)
      end

      it "detects transliterations in a Ractor" do
        out = ractor_value(Ractor.new do
          Interscript.detect("привет", "privet", map_pattern: "icao-ukr-*", multiple: true)
        end)

        expect(out).to eq(
          Interscript.detect("привет", "privet", map_pattern: "icao-ukr-*", multiple: true)
        )
      end
    end

    describe "the wasm engine" do
      it "transliterates in a Ractor" do
        begin
          require "wasmtime"
        rescue LoadError
          skip "wasmtime is not installed"
        end

        # wasmtime 50.0.0 on Ruby 4.1 intermittently panics in its
        # trap-handler stack (core::ptr::eq(head, self)) when a wasm call
        # runs in a Ractor after the main Ractor used the native engine.
        if Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("4.1")
          skip "wasmtime 50 has an intermittent Ractor trap-handler panic on Ruby 4.1"
        end

        out = ractor_value(Ractor.new do
          Interscript.transliterate("bgnpcgn-ukr-Cyrl-Latn-2019", "Антон",
            compiler: Interscript::WasmEngine)
        end)

        expect(out).to eq("Anton")
      end
    end

    describe "the Ruby DSL (.imp) fallback" do
      it "runs in a Ractor" do
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, "ractor-legacy.imp"), <<~IMP)
            stage do
              sub "ab", "b"
            end
          IMP

          out = ractor_value(Ractor.new(dir) do |load_path|
            Interscript.load_path.unshift(load_path)
            Interscript.transliterate("ractor-legacy", "aab")
          end)

          expect(out).to eq("ab")
        end
      end
    end

    describe "the Ruby Interpreter's ISC parser" do
      it "refuses a reversed map name in a non-main Ractor with a named error" do
        message = ractor_value(Ractor.new do
          Interscript.transliterate("bgnpcgn-ukr-Latn-Cyrl-2019", "Anton")
        rescue Interscript::SystemConversionError => e
          e.message
        end)

        expect(message).to match(/cannot run in a non-main Ractor/)
      end

      it "refuses each: enumeration in a non-main Ractor the same way" do
        message = ractor_value(Ractor.new do
          Interscript.transliterate_each("bgnpcgn-ukr-Cyrl-Latn-2019", "Антон").to_a
        rescue Interscript::SystemConversionError => e
          e.message
        end)

        expect(message).to match(/cannot run in a non-main Ractor/)
      end

      it "refuses Interscript.parse in a non-main Ractor the same way" do
        message = ractor_value(Ractor.new do
          Interscript.parse("bgnpcgn-ukr-Cyrl-Latn-2019")
        rescue Interscript::SystemConversionError => e
          e.message
        end)

        expect(message).to match(/cannot run in a non-main Ractor/)
      end
    end
  end
end
