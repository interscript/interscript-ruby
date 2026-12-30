# frozen_string_literal: true

require "interscript"
require "support/wasm_runtime"

# The wasm engine behind the compiler interface — what a user reaches
# through `compiler: Interscript::WasmEngine`. The embed itself (imports,
# memory contract, status codes) is spec/interscript/wasm/runtime_spec.rb;
# byte parity over the golden corpus is spec/wasm_engine_parity_spec.rb.
# These examples need only the maps gem and the in-repo fixtures.
RSpec.describe Interscript::WasmEngine do
  include WasmSpecSupport

  # A map of the corpus the gem ships (ISO 9:2026, Russian).
  let(:rus) { "iso-rus-Cyrl-Latn-9-2026" }

  around do |example|
    Interscript.load_path.unshift(WasmSpecSupport::FIXTURES)
    example.run
    Interscript.load_path.delete(WasmSpecSupport::FIXTURES)
  end

  after(:all) { described_class.reset_runtime! }

  it "is a language-aware engine the public API accepts" do
    expect(described_class.ancestors).to include(Interscript::Compiler, Interscript::LanguageAware)
  end

  describe "Interscript.transliterate" do
    it "transliterates through the wasm engine and matches the Regexp executor" do
      %w[Кириллица Москва Санкт-Петербург].each do |text|
        wasm = Interscript.transliterate(rus, text, compiler: described_class)
        expect(wasm.encoding).to eq(Encoding::UTF_8)
        expect(wasm).to eq(Interscript.transliterate(rus, text, compiler: Interscript::Interpreter))
      end
    end

    it "walks a dependency chain the engine names, dependencies first" do
      engine = described_class.call("wf1-dependent")
      expect(engine.map_dependencies).to eq(["base"])
      # No language selected: the override row is `when tha`-guarded and
      # therefore inert (spec §5.1) — "ิ" stays, on both engines.
      expect(engine.call("กะาิ")).to eq("gaāิ")
      expect(engine.call("กะาิ")).to eq(Interscript.transliterate("wf1-dependent", "กะาิ"))
      expect(described_class.runtime.has_map?("wf1-base")).to be(true)
    end

    it "takes the ISC-WF-1 W3 language selection" do
      engine = described_class.call("wf1-dependent")
      expect(engine.call("กะาิ")).to eq("gaāิ")
      expect(engine.call("กะาิ", language: :tha)).to eq("gaāyy")
      expect(engine.call("กะาิ", language: :tha)).to eq(Interscript.transliterate("wf1-dependent", "กะาิ", language: "tha"))
      expect(Interscript.transliterate("wf1-dependent", "กะาิ", compiler: described_class, language: "tha")).to eq("gaāyy")
    end

    it "runs a named stage and names a missing one like the Regexp executor" do
      engine = described_class.call(rus)
      expect(engine.stage_names).to include("main")
      expect(engine.call("Кириллица", :main)).to eq(engine.call("Кириллица"))
      expect { engine.call("Кириллица", :nope) }
        .to raise_error(Interscript::MapLogicError, %(stage "nope" not found in #{rus}))
    end

    it "composes \"a|b\" as the DSL does: a's main stage, then b's" do
      expect(Interscript.transliterate("wf1-base|wf1-dependent", "กะาิ", compiler: described_class))
        .to eq(Interscript.transliterate("wf1-dependent", Interscript.transliterate("wf1-base", "กะาิ"), compiler: described_class))
      expect { described_class.call("wf1-base|wf1-dependent").call("กะาิ", :nope) }
        .to raise_error(Interscript::MapLogicError, /not found in wf1-base\|wf1-dependent/)
    end

    it "reports the map's own embedded tests through the engine" do
      expect(described_class.call(rus).run_map_tests).to include("failed" => 0)
      expect(described_class.call("wf1-base").run_map_tests).to include("passed" => 1, "failed" => 0)
    end

    it "exposes the MapInfo the engine built" do
      info = described_class.call(rus).map_info
      expect(info).to include("name" => rus, "stages" => ["main"], "tests" => 356)
    end
  end

  # A corpus map whose rules carry to-side alternatives (bgnpcgn Syriac:
  # Wāw -> w/ū, Yōd -> y/ī, Taw -> t/th).
  let(:syc) { "bgnpcgn-syc-Syrc-Latn-2011" }

  describe "transliterate_each" do
    it "enumerates every alternative in Ruby's order, matching the Regexp executor" do
      %w[ܘ ܘܝ ܬ].each do |text|
        wasm = described_class.call(syc).call(text, each: true).to_a
        expect(wasm).to eq(Interscript.transliterate_each(syc, text, compiler: Interscript::Interpreter).to_a)
        expect(wasm).not_to be_empty
      end
      expect(described_class.call(syc).call("ܘ", each: true).to_a.length).to be > 1
    end

    it "returns an Enumerator without a block and yields each result with one" do
      engine = described_class.call(rus)
      expect(engine.call("Кириллица", each: true)).to be_a(Enumerator)
      expect(engine.call("Кириллица", each: true).to_a).to eq(["Kirillica"])

      outputs = []
      engine.call("Кириллица", each: true) { |out| outputs << out }
      expect(outputs).to eq(["Kirillica"])
    end

    it "reaches the enumeration through Interscript.transliterate_each with compiler:" do
      outputs = []
      Interscript.transliterate_each(syc, "ܘ", compiler: described_class) { |out| outputs << out }
      expect(outputs).to eq(Interscript.transliterate_each(syc, "ܘ", compiler: Interscript::Interpreter).to_a)
      expect(Interscript.transliterate_each(syc, "ܘ", compiler: described_class).to_a).to eq(outputs)
    end

    it "takes the ISC-WF-1 W3 language selection" do
      engine = described_class.call("wf1-dependent")
      expect(engine.call("กะาิ", each: true).to_a).to eq(["gaāิ"])
      expect(engine.call("กะาิ", each: true, language: :tha).to_a).to eq(["gaāyy"])
    end

    it "enumerates a \"a|b\" composition as the DSL does" do
      composed = described_class.call("wf1-base|wf1-dependent")
      expect(composed.call("กะาิ", each: true).to_a)
        .to eq(Interscript.transliterate_each("wf1-base|wf1-dependent", "กะาิ", compiler: Interscript::Interpreter).to_a)
      expect { composed.call("กะาิ", :nope, each: true).to_a }
        .to raise_error(Interscript::MapLogicError, /not found in wf1-base\|wf1-dependent/)
    end

    it "names a missing stage like the Regexp executor" do
      expect { described_class.call(rus).call("Кириллица", :nope, each: true).to_a }
        .to raise_error(Interscript::MapLogicError, %(stage "nope" not found in #{rus}))
    end
  end

  describe "reverse mode (reverse:)" do
    it "runs the document reversed, matching Document#reverse through the Regexp executor" do
      expected = Interscript::Interpreter.call(Interscript.parse(rus).reverse).call("Kirillica")
      expect(expected).to eq("Кириллица")
      expect(described_class.call(rus).call("Kirillica", reverse: true)).to eq(expected)
    end

    it "reverses a \"a|b\" composition in reverse order, as Document#reverse does" do
      composed = "wf1-base|wf1-dependent"
      text = "kaāi"
      expected = Interscript::Interpreter.call(Interscript.parse(composed).reverse).call(text)
      expect(expected).to eq("กะาิ")
      expect(described_class.call(composed).call(text, reverse: true)).to eq(expected)
    end

    it "refuses to enumerate a reversed document" do
      expect { described_class.call(rus).call("Kirillica", each: true, reverse: true) }
        .to raise_error(Interscript::SystemConversionError, /reversed document/)
    end
  end

  describe "reverse-name lookup" do
    it "serves a reversed map name through the loaded forward closure (DSL.parse parity)" do
      reversed = Interscript::Node::Document.reverse_name("un-ell-Grek-Latn-1987-ts")
      expect(File.exist?(File.join(Interscript.map_locations.first, "#{reversed}.isc"))).to be(false)
      expect(Interscript.transliterate(reversed, "Éna", compiler: Interscript::Interpreter)).to eq("Ένα")
      expect(Interscript.transliterate(reversed, "Éna", compiler: described_class)).to eq("Ένα")
      expect(described_class.runtime.has_map?("un-ell-Grek-Latn-1987-ts")).to be(true)
      expect(described_class.call(reversed).stage_names).to include("main")
    end
  end

  describe "what it cannot do" do
    it "does not load a Ruby document node" do
      expect { described_class.call(Interscript::DSL.parse(rus)) }
        .to raise_error(Interscript::SystemConversionError, /by map name, not Interscript::Node::Document/)
    end

    it "raises the engine's named error for a map the load path lacks" do
      expect { described_class.call("no-such-map-at-all") }.to raise_error(Interscript::MapNotFoundError)
    end
  end

  describe "the process-wide runtime" do
    it "accumulates maps across calls and is dropped by reset_runtime!" do
      described_class.call("wf1-base")
      runtime = described_class.runtime
      expect(runtime).to be(described_class.runtime)
      expect(runtime.has_map?("wf1-base")).to be(true)
      described_class.reset_runtime!
      expect(described_class.runtime).not_to be(runtime)
      expect(described_class.runtime.has_map?("wf1-base")).to be(false)
    end
  end
end
