# frozen_string_literal: true

require "yeptris"
require "tmpdir"
require "interscript"
require "support/wasm_runtime"

# Map resolution for the wasm engine: names to sources over
# Interscript.locate, closures walked by the engine's own answers.
RSpec.describe Interscript::Wasm::Loader do
  include WasmSpecSupport

  around do |example|
    Interscript.load_path.unshift(WasmSpecSupport::FIXTURES)
    example.run
    Interscript.load_path.delete(WasmSpecSupport::FIXTURES)
  end

  describe ".load_closure" do
    it "loads a map's dependencies first, asking the engine what is missing" do
      runtime = Interscript::Wasm::Runtime.new
      loaded = described_class.load_closure(runtime, "wf1-dependent")
      expect(loaded).to eq(["wf1-base", "wf1-dependent"])
      expect(Yeptris::JSON.load(runtime.map_names)).to contain_exactly("wf1-base", "wf1-dependent")
      expect(runtime.transliterate("wf1-dependent", "กะาิ")).to eq("gaāิ")
    end

    it "leaves the names already loaded alone" do
      runtime = Interscript::Wasm::Runtime.new
      runtime.load_map("wf1-base", WasmSpecSupport::WF1_BASE)
      expect(described_class.load_closure(runtime, "wf1-dependent")).to eq(["wf1-dependent"])
      expect(described_class.load_closure(runtime, "wf1-dependent")).to eq([])
    end

    it "reads the sources from the load path, byte for byte" do
      expect(described_class.source("wf1-base")).to eq(WasmSpecSupport::WF1_BASE)
    end

    it "names a dependency the load path cannot resolve" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "ld-orphan.isc"), 'system "x" { dependency "ld-no-such-dep" as d stage main { run map.d.stage.main } }')
        Interscript.load_path.unshift(dir)
        error = nil
        begin
          described_class.load_closure(Interscript::Wasm::Runtime.new, "ld-orphan")
        rescue Interscript::MapNotFoundError => e
          error = e
        ensure
          Interscript.load_path.delete(dir)
        end
        expect(error.message).to include("ld-no-such-dep")
      end
    end

    it "names a chain that closes on itself" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "ld-cyc-a.isc"), 'system "x" { dependency "ld-cyc-b" as b stage main { run map.b.stage.main } }')
        File.write(File.join(dir, "ld-cyc-b.isc"), 'system "y" { dependency "ld-cyc-a" as a stage main { run map.a.stage.main } }')
        Interscript.load_path.unshift(dir)
        begin
          expect { described_class.load_closure(Interscript::Wasm::Runtime.new, "ld-cyc-a") }
            .to raise_error(Interscript::MapLogicError, "dependency cycle: ld-cyc-a -> ld-cyc-b -> ld-cyc-a")
        ensure
          Interscript.load_path.delete(dir)
        end
      end
    end

    it "refuses a legacy .imp map by name" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "ld-legacy.imp"), "stage {}\n")
        Interscript.load_path.unshift(dir)
        begin
          expect { described_class.locate("ld-legacy") }
            .to raise_error(Interscript::SystemConversionError, /legacy \.imp map/)
        ensure
          Interscript.load_path.delete(dir)
        end
      end
    end
  end

  describe ".canonical_name" do
    it "falls back to the reverse-name sibling, and keeps the original error otherwise" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "ld-rev-Cyrl-Latn-1.isc"),
          'system "T:ld-rev-Cyrl-Latn:1" { stage main { sub "б" "b" } }')
        Interscript.load_path.unshift(dir)
        begin
          expect(described_class.canonical_name("ld-rev-Cyrl-Latn-1")).to eq("ld-rev-Cyrl-Latn-1")
          expect(described_class.canonical_name("ld-rev-Latn-Cyrl-1")).to eq("ld-rev-Cyrl-Latn-1")
          expect { described_class.canonical_name("ld-rev-nope-1") }
            .to raise_error(Interscript::MapNotFoundError, /ld-rev-nope-1/)
        ensure
          Interscript.load_path.delete(dir)
        end
      end
    end

    it "a real map wins over an already-loaded reverse-name sibling" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "ld-pair-Cyrl-Latn-1.isc"),
          'system "T:ld-pair-Cyrl-Latn:1" { stage main { sub "б" "b" } }')
        File.write(File.join(dir, "ld-pair-Latn-Cyrl-1.isc"),
          'system "T:ld-pair-Latn-Cyrl:1" { stage main { sub "b" "β" } }')
        Interscript.load_path.unshift(dir)
        begin
          runtime = Interscript::Wasm::Runtime.new
          expect(described_class.load_closure(runtime, "ld-pair-Cyrl-Latn-1")).to eq(["ld-pair-Cyrl-Latn-1"])
          expect(runtime.transliterate("ld-pair-Cyrl-Latn-1", "б")).to eq("b")
          expect(described_class.load_closure(runtime, "ld-pair-Latn-Cyrl-1")).to eq(["ld-pair-Latn-Cyrl-1"])
          expect(runtime.transliterate("ld-pair-Latn-Cyrl-1", "b")).to eq("β")
        ensure
          Interscript.load_path.delete(dir)
        end
      end
    end
  end
end
