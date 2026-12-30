# frozen_string_literal: true

# The default engine (ruby#893): an omitted `compiler:` selects the native
# engine, which hands a map to the Regexp executor when it cannot serve it.
# The native surface itself is spec/interscript/native_engine_spec.rb.

require "interscript"
require "tmpdir"

RSpec.describe "the default engine" do
  let(:russian) { "iso-rus-Cyrl-Latn-9-2026" }

  around(:each) do |example|
    strict = Interscript::NativeEngine.strict
    Interscript::NativeEngine.strict = false
    example.run
  ensure
    Interscript::NativeEngine.strict = strict
  end

  it "is the native engine" do
    expect(Interscript.default_compiler).to eq(Interscript::NativeEngine)
  end

  it "transliterates with no compiler given" do
    expect(Interscript.transliterate(russian, "Кириллица")).to eq("Kirillica")
  end

  it "serves a map natively when the extension is loaded" do
    skip "the native engine is not built" unless Interscript::NativeEngine.available?

    engine = Interscript.load(russian)
    expect(engine).to be_a(Interscript::NativeEngine)
    expect(engine.native?).to be true
  end

  it "serves each: natively" do
    skip "the native engine is not built" unless Interscript::NativeEngine.available?

    engine = Interscript.load(russian, {})
    outs = []
    engine.call("Кириллица", each: true) { |out| outs << out }
    expect(outs).to eq(["Kirillica"])
    expect(engine.native?).to be true
    expect(engine.fallback_reason).to be_nil
  end

  it "says why a map was routed" do
    skip "the native engine is not built" unless Interscript::NativeEngine.available?

    engine = Interscript.load("var-ara-Arab-Arab-rababa")
    expect(engine.fallback_reason).to match(/funcall/)
  end

  it "routes a map the core cannot serve to the Regexp executor" do
    skip "the native engine is not built" unless Interscript::NativeEngine.available?

    engine = Interscript.load("var-ara-Arab-Arab-rababa")
    expect(engine.native?).to be false
    expect(engine.fallback_reason).to match(/funcall/)
  end

  it "routes a legacy .imp map to the Regexp executor" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "default-engine-legacy.imp"), <<~IMP)
        stage do
          sub "ab", "b"
        end
      IMP
      Interscript.load_path.unshift(dir)
      engine = Interscript.load("default-engine-legacy", {})
      expect(engine.native?).to be false
      expect(engine.fallback_reason).to match(/legacy \.imp map/) if Interscript::NativeEngine.available?
      expect(engine.call("aab")).to eq("ab")
      expect(engine.call("b", reverse: true)).to eq("ab")
    ensure
      Interscript.load_path.delete(dir)
    end
  end

  it "serves a reversed map name natively" do
    skip "the native engine is not built" unless Interscript::NativeEngine.available?

    engine = Interscript.load("iso-rus-Latn-Cyrl-9-2026", {})
    expect(engine.native?).to be true
    expect(engine.fallback_reason).to be_nil
    expect(engine.call("Kirillica")).to eq("Кириллица")
    expect(Interscript.transliterate("iso-rus-Latn-Cyrl-9-2026", "Kirillica")).to eq("Кириллица")
  end

  it "raises the same error for a map that exists in neither direction" do
    expect {
      Interscript.transliterate("nope-9.9", "x")
    }.to raise_error(Interscript::MapNotFoundError)
  end

  it "routes everything to the Regexp executor when the extension is absent" do
    allow(Interscript::NativeEngine).to receive(:available?).and_return(false)
    engine = Interscript.load(russian, {})
    expect(engine.native?).to be false
    expect(engine.fallback_reason).to match(/not loaded/)
    expect(engine.call("Кириллица")).to eq("Kirillica")
    expect(engine.call("Кириллица", each: true).to_a).to eq(["Kirillica"])
  end

  it "keeps the native surfaces native-only on a routed map" do
    engine = Interscript.load("var-ara-Arab-Arab-rababa", {})
    expect { engine.map_info }.to raise_error(Interscript::MapLogicError, /native engine surface/)
  end
end

RSpec.describe Interscript::WasmEngine do
  it "says it is deprecated, once" do
    expect { described_class.warn_deprecation }.to output(/deprecated/).to_stderr
    expect(described_class.deprecation_warned?).to be true
  end
end
