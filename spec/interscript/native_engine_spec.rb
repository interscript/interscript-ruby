# frozen_string_literal: true

# The native engine behind the Compiler contract (interscript-ruby#892),
# exercised strict: with the routing off, nothing here can pass through a
# fallback to the Regexp executor. Skipped when the engine is not built: a
# checkout without `rake compile`, an engine that cannot load it, or
# INTERSCRIPT_NATIVE=0 at install time. The routing itself is
# spec/interscript/default_engine_spec.rb.

require "interscript"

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

    it "does not enumerate alternatives" do
      engine = described_class.call(russian)
      expect {
        engine.call("Антон", each: true)
      }.to raise_error(Interscript::SystemConversionError, /enumerate alternatives/)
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
  end
end
