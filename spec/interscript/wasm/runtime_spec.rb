# frozen_string_literal: true

require "yeptris"
require "interscript"
require "support/wasm_runtime"

# The C-ABI host: the contract of interscript-rs src/capi.rs as the
# vendored module behaves under wasmtime-rb — the import object, the
# memory contract, the status codes, the strings. These specs need no
# maps corpus: the maps are written here.
RSpec.describe Interscript::Wasm::Runtime do
  include WasmSpecSupport

  # Distinct names per example: the runtime is shared across files.
  let(:tiny) { unique_map_name("rt-tiny") }
  let(:runtime) { wasm_runtime }

  describe "the import object" do
    it "defines every import the module declares, by the stable part of its name" do
      imports = runtime.imports
      expect(imports.map { |_, name| name.sub(/_[0-9a-f]{16}\z/, "") }).to contain_exactly(
        "__wbindgen_externref_statics_end", "__wbindgen_object_drop_ref", "__wbg_getRandomValues",
        "__wbindgen_describe", "__wbindgen_externref_table_set_null", "__wbindgen_externref_table_grow"
      )
      expect(imports.map(&:first).uniq).to contain_exactly("__wbindgen_placeholder__", "__wbindgen_externref_xform__")
    end

    it "reaches only getRandomValues (the hasher seed), once per runtime" do
      fresh = Interscript::Wasm::Runtime.new
      expect(fresh.import_calls).to be_empty
      fresh.load_map(tiny, WasmSpecSupport::TINY)
      expect(fresh.import_calls.keys).to all(include("getRandomValues"))
      expect(fresh.import_calls.values.sum).to eq(1)
      fresh.load_map("#{tiny}-again", WasmSpecSupport::TINY)
      fresh.transliterate(tiny, "aba")
      expect(fresh.import_calls.values.sum).to eq(1)
    end
  end

  describe "#load_map" do
    it "returns nil on success and nil again when the name is replaced" do
      expect(runtime.load_map(tiny, WasmSpecSupport::TINY)).to be_nil
      expect(runtime.load_map(tiny, WasmSpecSupport::TINY)).to be_nil
      expect(runtime.has_map?(tiny)).to be(true)
    end

    it "returns the not-yet-loaded dependencies a map declares, by name" do
      expect(runtime.load_map("#{tiny}-needy", WasmSpecSupport::NEEDY.gsub('"tiny"', "\"#{tiny}\""))).to eq([tiny])
      expect(runtime.load_map(tiny, WasmSpecSupport::TINY)).to be_nil
      expect(runtime.load_map("#{tiny}-needy", WasmSpecSupport::NEEDY.gsub('"tiny"', "\"#{tiny}\""))).to be_nil
    end

    it "raises the engine's parse failure as Interscript::Isc::ParseError" do
      expect { runtime.load_map("#{tiny}-bad", "system {") }
        .to raise_error(Interscript::Isc::ParseError, /\A#{tiny}-bad at offset 7 /)
    end
  end

  describe "#transliterate" do
    before { runtime.load_map(tiny, WasmSpecSupport::TINY) }

    it "returns UTF-8 bytes" do
      out = runtime.transliterate(tiny, "aba")
      expect(out).to eq("bcb")
      expect(out.encoding).to eq(Encoding::UTF_8)
    end

    it "takes the empty input as a null pointer with length zero and returns the empty string" do
      expect(runtime.transliterate(tiny, "")).to eq("")
    end

    it "replaces invalid UTF-8 with U+FFFD on the way in (the TextEncoder behaviour)" do
      expect(runtime.transliterate(tiny, "a\xFFa".dup.force_encoding(Encoding::UTF_8))).to eq("b�b")
    end

    it "carries an input far past the initial memory (allocations grow; the base is never cached)" do
      expect(runtime.transliterate(tiny, "a" * 200_000)).to eq("b" * 200_000)
      expect(runtime.transliterate(tiny, "aba")).to eq("bcb")
    end

    it "raises Interscript::MapNotFoundError for a map that is not loaded" do
      expect { runtime.transliterate("#{tiny}-absent", "aba") }.to raise_error(Interscript::MapNotFoundError)
    end

    it "names a missing stage (iscrs_transliterate_stage)" do
      expect { runtime.transliterate_stage(tiny, "nope", "aba") }
        .to raise_error(Interscript::MapLogicError, /stage "nope" not found/)
      expect(runtime.transliterate_stage(tiny, "main", "aba")).to eq("bcb")
    end

    it "takes an optional language (iscrs_transliterate_lang)" do
      expect(runtime.transliterate_lang(tiny, "aba", nil)).to eq("bcb")
      expect(runtime.transliterate_lang(tiny, "aba", "xx")).to eq("bcb")
    end
  end

  describe "#transliterate_each" do
    let(:each_map) { unique_map_name("rt-each") }
    let(:source) do
      <<~ISC
        system "WF1:#{each_map}:1" {
          tests { "XY" -> "ac" }
          stage main {
            sub "X" any(["a", "b"])
            sub "Y" any(["c", "d"])
          }
          stage alt { sub "X" "z" }
        }
      ISC
    end

    before { runtime.load_map(each_map, source) }

    it "returns the alternatives as a JSON array in Ruby's enumeration order" do
      expect(Yeptris::JSON.load(runtime.transliterate_each(each_map, "main", "XY")))
        .to eq(%w[ac ad bc bd])
      # Every rule's to-side alternatives join the product, matched or not
      # (Ruby's Interpreter counts them at build time): Y's two choices
      # repeat each of X's two results.
      expect(Yeptris::JSON.load(runtime.transliterate_each(each_map, "main", "X"))).to eq(%w[a a b b])
    end

    it "runs a named stage and takes an optional language" do
      expect(Yeptris::JSON.load(runtime.transliterate_each(each_map, "alt", "X"))).to eq(["z"])
      expect(Yeptris::JSON.load(runtime.transliterate_each(each_map, "main", "XY", language: "xx")))
        .to eq(%w[ac ad bc bd])
    end

    it "names a missing stage and an unloaded map" do
      expect { runtime.transliterate_each(each_map, "nope", "XY") }
        .to raise_error(Interscript::MapLogicError, /stage "nope" not found/)
      expect { runtime.transliterate_each("#{each_map}-absent", "main", "XY") }
        .to raise_error(Interscript::MapNotFoundError)
    end
  end

  describe "#transliterate_reverse" do
    let(:rev_map) { unique_map_name("rt-rev-Cyrl-Latn") }
    let(:reversed) { Interscript::Node::Document.reverse_name(rev_map) }
    let(:source) do
      <<~ISC
        system "WF1:#{rev_map}:1" {
          stage main { sub "а" "a" }
          stage alt { sub "б" "b" }
        }
      ISC
    end

    before { runtime.load_map(rev_map, source) }

    it "runs the loaded document reversed (iscrs_transliterate_reverse)" do
      expect(runtime.transliterate(rev_map, "а")).to eq("a")
      expect(runtime.transliterate_reverse(rev_map, "a")).to eq("а")
      expect(runtime.transliterate_reverse(reversed, "а")).to eq("a")
    end

    it "runs one named stage reversed (iscrs_transliterate_reverse_stage)" do
      expect(runtime.transliterate_stage(reversed, "alt", "b")).to eq("б")
      expect(runtime.transliterate_reverse_stage(rev_map, "alt", "b")).to eq("б")
      expect(runtime.transliterate_reverse_stage(rev_map, "alt", "b", language: "xx")).to eq("б")
      expect { runtime.transliterate_reverse_stage(rev_map, "nope", "b") }
        .to raise_error(Interscript::MapLogicError, /stage "nope" not found/)
    end

    it "resolves a reverse-name sibling through the ordinary exports" do
      expect(runtime.transliterate(reversed, "a")).to eq("а")
      expect(Yeptris::JSON.load(runtime.transliterate_each(reversed, "main", "a"))).to eq(["а"])
    end

    it "raises MapNotFoundError for a map that is not loaded" do
      expect { runtime.transliterate_reverse("#{rev_map}-absent", "a") }
        .to raise_error(Interscript::MapNotFoundError)
    end
  end

  describe "introspection" do
    before { runtime.load_map(tiny, WasmSpecSupport::TINY) }

    it "counts and lists the loaded maps" do
      expect(runtime.has_map?(tiny)).to be(true)
      expect(runtime.map_names).to include(tiny)
      expect(runtime.map_count).to be >= 1
    end

    it "returns the MapInfo JSON, and the engine's error for an unloaded name" do
      info = Yeptris::JSON.load(runtime.map_info(tiny))
      expect(info).to include("name" => tiny, "system_code" => "WF1:tiny-Latn:Latn:2026", "stages" => ["main"])
      expect { runtime.map_info("#{tiny}-absent") }.to raise_error(Interscript::MapLogicError, /is not loaded/)
    end

    it "returns the embedded tests as a TestReport" do
      expect(Yeptris::JSON.load(runtime.run_map_tests(tiny))).to include("passed" => 1, "failed" => 0)
    end
  end

  describe "#load_bundle" do
    it "loads a bundle dependency-first and reports the maps that did not build" do
      bundle = Yeptris::JSON.dump({"format" => "interscript-isc-bundle", "version" => 1,
        "maps" => {"#{tiny}-b1" => WasmSpecSupport::TINY, "#{tiny}-b2" => "system {"}})
      expect(runtime.load_bundle(bundle)).to eq(Interscript::Wasm::Runtime::PARTIAL)
      report = Yeptris::JSON.load(runtime.last_load_report)
      expect(report["loaded"].map { |m| m["name"] }).to eq(["#{tiny}-b1"])
      expect(report["failed"].map(&:first)).to eq(["#{tiny}-b2"])
      expect(report["failed"].first.last).to include("parse failed in #{tiny}-b2 at offset 7")
    end
  end

  describe "#close" do
    it "releases the engine handle and refuses further calls" do
      runtime = Interscript::Wasm::Runtime.new
      expect(runtime.load_map(tiny, WasmSpecSupport::TINY)).to be_nil
      runtime.close
      expect(runtime).to be_closed
      expect { runtime.version }.to raise_error(Interscript::Wasm::ClosedError)
    end
  end
end
