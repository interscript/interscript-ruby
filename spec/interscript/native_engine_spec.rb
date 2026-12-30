# frozen_string_literal: true

# The native engine behind the Compiler contract (interscript-ruby#892),
# exercised strict: with the routing off, nothing here can pass through a
# fallback to the Regexp executor. Skipped when the engine is not built: a
# checkout without `rake compile`, an engine that cannot load it, or
# INTERSCRIPT_NATIVE=0 at install time. The routing itself is
# spec/interscript/default_engine_spec.rb.

require "interscript"
require "support/wasm_runtime"
require "tmpdir"

if Interscript::NativeEngine.available?
  RSpec.describe Interscript::NativeEngine do
    around(:each) do |example|
      strict = described_class.strict
      described_class.strict = true
      example.run
    ensure
      described_class.strict = strict
    end

    after(:each) { described_class.reset_engine! }

    let(:russian) { "bgnpcgn-ukr-Cyrl-Latn-2019" }
    # A corpus map whose rules carry to-side alternatives (bgnpcgn Syriac:
    # Wāw -> w/ū, Yōd -> y/ī, Taw -> t/th).
    let(:syc) { "bgnpcgn-syc-Syrc-Latn-2011" }

    it "exposes the engine's version" do
      expect(described_class.version).to match(/\A\d+\.\d+\.\d+\z/)
    end

    it "transliterates through the Compiler interface" do
      out = Interscript.transliterate(russian, "Антон", {}, compiler: described_class)
      expect(out).to eq("Anton")
    end

    it "walks dependencies through the engine's own parser helper" do
      out = Interscript.transliterate("bgnpcgn-mkd-Cyrl-Latn-1981", "Антон", {}, compiler: described_class)
      expect(out).to be_a(String)
      expect(out).not_to be_empty
      engine = described_class.call("bgnpcgn-mkd-Cyrl-Latn-1981")
      expect(engine.map_dependencies).to include("var-Cyrl")
    end

    it "reports the engine's MapInfo" do
      engine = described_class.call(russian)
      info = engine.map_info
      expect(info).to include("name" => russian, "stages" => ["main"])
      expect(info.keys).to include("system_code", "rulesets", "dependencies", "languages", "tests")
    end

    it "runs the map's embedded tests through the engine" do
      engine = described_class.call(russian)
      report = engine.run_map_tests
      expect(report).to include("passed", "failed", "failures")
      expect(report["passed"] + report["failed"]).to be > 0
    end

    it "raises MapNotFoundError for an unknown map" do
      expect {
        described_class.call("nope-9.9")
      }.to raise_error(Interscript::MapNotFoundError)
    end

    it "raises, not routes, for a funcall the build cannot run" do
      # The map loads (the rababa funcall is a recognised funcall since
      # engine 0.4.5); the gem's engine carries no ml feature, so the run
      # is what raises in strict mode.
      engine = described_class.call("var-ara-Arab-Arab-rababa")
      expect {
        engine.call("قطر")
      }.to raise_error(Interscript::SystemConversionError, /funcall/)
    end

    describe "stages and language selection" do
      around do |example|
        Interscript.load_path.unshift(WasmSpecSupport::FIXTURES)
        example.run
      ensure
        Interscript.load_path.delete(WasmSpecSupport::FIXTURES)
      end

      it "runs a named stage like the Regexp executor" do
        map = "mvd-rus-Cyrl-Latn-2008"
        engine = described_class.call(map)
        expect(engine.stage_names).to include("main", "translit")
        %w[Ева Адъютантов].each do |text|
          expected_stage = Interscript.load(map, compiler: Interscript::Interpreter).call(text, :translit)
          expected_main = Interscript.load(map, compiler: Interscript::Interpreter).call(text)
          expect(engine.call(text, :translit)).to eq(expected_stage)
          expect(engine.call(text, :main)).to eq(expected_main)
        end
        expect { engine.call("Ева", :nope) }
          .to raise_error(Interscript::MapLogicError, %(stage "nope" not found in #{map}))
      end

      it "takes the ISC-WF-1 W3 language selection" do
        engine = described_class.call("wf1-dependent")
        expect(engine.call("กะาิ")).to eq("gaāิ")
        expect(engine.call("กะาิ", language: :tha)).to eq("gaāyy")
        expect(engine.call("กะาิ", :main, language: :tha)).to eq("gaāyy")
        expect(Interscript.transliterate("wf1-dependent", "กะาิ", compiler: described_class, language: "tha"))
          .to eq("gaāyy")
      end

      it "composes \"a|b\" as the DSL does: a's main stage, then b's" do
        composed = "wf1-base|wf1-dependent"
        expected = Interscript.transliterate("wf1-dependent",
          Interscript.transliterate("wf1-base", "กะาิ", compiler: Interscript::Interpreter),
          compiler: Interscript::Interpreter)
        expect(Interscript.transliterate(composed, "กะาิ", compiler: described_class)).to eq(expected)
        expect { described_class.call(composed).call("กะาิ", :nope) }
          .to raise_error(Interscript::MapLogicError, /not found in wf1-base\|wf1-dependent/)
      end

      it "enumerates a named stage and its language selection" do
        engine = described_class.call("wf1-dependent")
        expect(engine.call("กะาิ", each: true).to_a).to eq(["gaāิ"])
        expect(engine.call("กะาิ", each: true, language: :tha).to_a).to eq(["gaāyy"])
      end
    end

    describe "transliterate_each" do
      around do |example|
        Interscript.load_path.unshift(WasmSpecSupport::FIXTURES)
        example.run
      ensure
        Interscript.load_path.delete(WasmSpecSupport::FIXTURES)
      end
      it "enumerates every alternative in Ruby's order, matching the Regexp executor" do
        %w[ܘ ܘܝ ܬ].each do |text|
          native = described_class.call(syc).call(text, each: true).to_a
          expect(native).to eq(Interscript.transliterate_each(syc, text, compiler: Interscript::Interpreter).to_a)
          expect(native).not_to be_empty
        end
        expect(described_class.call(syc).call("ܘ", each: true).to_a.length).to be > 1
      end

      it "returns an Enumerator without a block and yields each result with one" do
        engine = described_class.call(russian)
        expect(engine.call("Антон", each: true)).to be_a(Enumerator)
        expect(engine.call("Антон", each: true).to_a).to eq(["Anton"])

        outputs = []
        engine.call("Антон", each: true) { |out| outputs << out }
        expect(outputs).to eq(["Anton"])
      end

      it "reaches the enumeration through Interscript.transliterate_each with compiler:" do
        outputs = []
        Interscript.transliterate_each(syc, "ܘ", compiler: described_class) { |out| outputs << out }
        expect(outputs).to eq(Interscript.transliterate_each(syc, "ܘ", compiler: Interscript::Interpreter).to_a)
        expect(Interscript.transliterate_each(syc, "ܘ", compiler: described_class).to_a).to eq(outputs)
      end

      it "enumerates a \"a|b\" composition as the DSL does" do
        composed = described_class.call("wf1-base|wf1-dependent")
        expected = Interscript.transliterate_each("wf1-base|wf1-dependent", "กะาิ", compiler: Interscript::Interpreter).to_a
        expect(composed.call("กะาิ", each: true).to_a).to eq(expected)
        expect { composed.call("กะาิ", :nope, each: true).to_a }
          .to raise_error(Interscript::MapLogicError, /not found in wf1-base\|wf1-dependent/)
      end

      it "names a missing stage like the Regexp executor" do
        expect { described_class.call(russian).call("Кириллица", :nope, each: true).to_a }
          .to raise_error(Interscript::MapLogicError, %(stage "nope" not found in #{russian}))
      end

      it "exposes transliterate_each and transliterate_each_stage on the binding" do
        described_class.call(syc)
        engine = described_class.engine
        expect(engine.transliterate_each(syc, "ܘ"))
          .to eq(Interscript.transliterate_each(syc, "ܘ", compiler: Interscript::Interpreter).to_a)
        expect(engine.transliterate_each_stage(syc, "main", "ܘ", nil))
          .to eq(engine.transliterate_each(syc, "ܘ"))
      end
    end

    describe "reverse mode (reverse:)" do
      around do |example|
        Interscript.load_path.unshift(WasmSpecSupport::FIXTURES)
        example.run
      ensure
        Interscript.load_path.delete(WasmSpecSupport::FIXTURES)
      end

      it "runs the document reversed, matching Document#reverse through the Regexp executor" do
        expected = Interscript::Interpreter.call(Interscript.parse(russian).reverse).call("Anton")
        expect(expected).to eq("Антон")
        expect(described_class.call(russian).call("Anton", reverse: true)).to eq(expected)
      end

      it "reverses a named stage like the Regexp executor" do
        map = "mvd-rus-Cyrl-Latn-2008"
        expected = Interscript::Interpreter.call(Interscript.parse(map).reverse).call("Eva", :translit)
        expect(described_class.call(map).call("Eva", :translit, reverse: true)).to eq(expected)
      end

      it "reverses a \"a|b\" composition in reverse order, as Document#reverse does" do
        composed = "wf1-base|wf1-dependent"
        text = "kaāi"
        expected = Interscript::Interpreter.call(Interscript.parse(composed).reverse).call(text)
        expect(expected).to eq("กะาิ")
        expect(described_class.call(composed).call(text, reverse: true)).to eq(expected)
      end

      it "refuses to enumerate a reversed document" do
        expect { described_class.call(russian).call("Anton", each: true, reverse: true) }
          .to raise_error(Interscript::SystemConversionError, /reversed document/)
      end

      it "exposes transliterate_reverse and transliterate_reverse_stage on the binding" do
        described_class.call(russian)
        described_class.call("mvd-rus-Cyrl-Latn-2008")
        engine = described_class.engine
        expect(engine.transliterate_reverse(russian, "Anton")).to eq("Антон")
        expected = Interscript::Interpreter.call(Interscript.parse("mvd-rus-Cyrl-Latn-2008").reverse).call("Eva", :translit)
        expect(engine.transliterate_reverse_stage("mvd-rus-Cyrl-Latn-2008", "translit", "Eva", nil)).to eq(expected)
      end
    end

    describe "reverse-name lookup" do
      it "serves a reversed map name through the loaded forward closure (DSL.parse parity)" do
        reversed = Interscript::Node::Document.reverse_name("un-ell-Grek-Latn-1987-ts")
        expect(File.exist?(File.join(Interscript.map_locations.first, "#{reversed}.isc"))).to be(false)
        expect(Interscript.transliterate(reversed, "Éna", compiler: Interscript::Interpreter)).to eq("Ένα")

        engine = described_class.call(reversed)
        expect(engine.native?).to be true
        expect(engine.call("Éna")).to eq("Ένα")
        expect(engine.stage_names).to include("main")
        expect(engine.map_info["name"]).to eq("un-ell-Grek-Latn-1987-ts")
        expect(described_class.engine.has_map?("un-ell-Grek-Latn-1987-ts")).to be(true)
      end

      it "reverses the reversed-name sibling back to the forward document" do
        reversed = Interscript::Node::Document.reverse_name("un-ell-Grek-Latn-1987-ts")
        expect(described_class.call(reversed).call("Ένα", reverse: true)).to eq("Éna")
      end

      it "enumerates alternatives through the reversed-name sibling" do
        reversed = Interscript::Node::Document.reverse_name(syc)
        expect(described_class.call(reversed).call("w", each: true).to_a)
          .to eq(Interscript.transliterate_each(reversed, "w", compiler: Interscript::Interpreter).to_a)
      end

      it "lets a real map win over a reversed-name sibling" do
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, "rt-pair-Cyrl-Latn-1.isc"),
            'system "T:rt-pair-Cyrl-Latn:1" { stage main { sub "б" "b" } }')
          File.write(File.join(dir, "rt-pair-Latn-Cyrl-1.isc"),
            'system "T:rt-pair-Latn-Cyrl:1" { stage main { sub "b" "β" } }')
          Interscript.load_path.unshift(dir)
          begin
            expect(described_class.call("rt-pair-Cyrl-Latn-1").call("б")).to eq("b")
            engine = described_class.call("rt-pair-Latn-Cyrl-1")
            expect(engine.call("b")).to eq("β")
            expect(engine.map_info["name"]).to eq("rt-pair-Latn-Cyrl-1")
          ensure
            Interscript.load_path.delete(dir)
          end
        end
      end
    end

    describe "detect" do
      it "ranks candidate maps by distance, ties by map id, skipping failures" do
        engine = InterscriptNative::Engine.new
        engine.load_map("tst-det-a-Latn-Latn-1", 'system "T:tst-det-a-Latn-Latn:1" { stage main { sub "a" "b" } }')
        engine.load_map("tst-det-b-Latn-Latn-1", 'system "T:tst-det-b-Latn-Latn:1" { stage main { sub "a" "x" } }')
        engine.load_map("tst-det-c-Latn-Latn-1", 'system "T:tst-det-c-Latn-Latn:1" { stage main { sub "a" "b" } }')

        expect(engine.detect("a", "b",
          ["tst-det-b-Latn-Latn-1", "tst-det-c-Latn-Latn-1", "tst-det-missing", "tst-det-a-Latn-Latn-1"]))
          .to eq(
            "tst-det-a-Latn-Latn-1" => 0,
            "tst-det-c-Latn-Latn-1" => 0,
            "tst-det-b-Latn-Latn-1" => 1
          )
      end

      it "agrees with the Regexp executor's detector on a corpus pattern" do
        expected = Interscript.detect("привет", "privet",
          map_pattern: "icao-ukr-*", multiple: true, compiler: Interscript::Interpreter)
        expect(Interscript.detect("привет", "privet", map_pattern: "icao-ukr-*", multiple: true))
          .to eq(expected)
      end
    end
  end
end
