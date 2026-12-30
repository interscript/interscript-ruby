# frozen_string_literal: true

require "spec_helper"
require "interscript/ml"
require "digest"
require "fileutils"
require "tmpdir"
require "yaml"

# Map-level rababa config keys (interscript-models SPEC.md §6): a config
# key shaped like an IMF model id resolves through the models.yaml
# registry (verified cache hit or sha256-verified download) and runs the
# artifact's runtime — the plane K-pass model or the IMF v1 greedy
# decode. The legacy `rababa-configs` table ("200", from the map gems)
# stays on the Rababa gem path.
RSpec.describe "rababa funcall with an IMF model id config" do
  let(:plane_zip) { File.expand_path("../fixtures/tiny-plane.zip", __dir__) }
  let(:imf_zip) { File.expand_path("../fixtures/tiny-imf-decode.zip", __dir__) }

  around do |example|
    saved_index = ENV["INTERSCRIPT_ML_INDEX"]
    saved_cache = ENV["INTERSCRIPT_ML_CACHE"]
    tmp = Dir.mktmpdir("rababa-model-id")
    @tmp = tmp
    example.run
  ensure
    ENV["INTERSCRIPT_ML_INDEX"] = saved_index
    ENV["INTERSCRIPT_ML_CACHE"] = saved_cache
    Interscript::Stdlib::Functions::RababaAdapter.reset_cache
    begin
      FileUtils.remove_entry(tmp) if tmp
    rescue SystemCallError
      # Windows: rubyzip's finalizer can still hold a cached zip open when
      # the example ends (the quirk imf_spec skips); the temp dir is
      # disposable.
    end
  end

  before { Interscript::Stdlib::Functions::RababaAdapter.reset_cache }
  after { Interscript::Stdlib::Functions::RababaAdapter.reset_cache }

  def write_index(entries)
    path = File.join(@tmp, "models.yaml")
    File.write(path, YAML.dump("version" => 1, "models" => entries))
    path
  end

  def entry_for(zip)
    {
      "filename" => File.basename(zip),
      "url" => "file://#{zip}",
      "sha256" => Digest::SHA256.file(zip).hexdigest
    }
  end

  def rababa(text, config:)
    Interscript::Stdlib::Functions.rababa(text, config: config)
  end

  it "runs a plane artifact named by a model id through the plane runtime" do
    ENV["INTERSCRIPT_ML_INDEX"] = write_index("tiny-plane-1.0" => entry_for(plane_zip))
    ENV["INTERSCRIPT_ML_CACHE"] = File.join(@tmp, "cache")

    out = rababa("كتب", config: "tiny-plane-1.0")
    expect(out).to eq("كُتُبُ")
    expect(out)
      .to eq(Interscript::ML::PlaneModel.from_zip(File.binread(plane_zip)).translate("كتب"))
    # second call reuses the cached verified artifact + diacritizer
    expect(rababa("كتب", config: "tiny-plane-1.0")).to eq("كُتُبُ")
  end

  it "runs an IMF v1 artifact named by a model id through the IMF runtime" do
    ENV["INTERSCRIPT_ML_INDEX"] = write_index("tiny-imf-decode-1.0" => entry_for(imf_zip))
    ENV["INTERSCRIPT_ML_CACHE"] = File.join(@tmp, "cache")

    # the fixture's greedy loop emits the byte 'A' then EOS
    expected = Interscript::ML::Byt5Onnx.new(imf_zip).translate("كتب")
    expect(expected).to eq("A")
    expect(rababa("كتب", config: "tiny-imf-decode-1.0")).to eq("A")
  end

  it "raises the registry's unknown-id error for a shaped key the index lacks" do
    ENV["INTERSCRIPT_ML_INDEX"] = write_index("tiny-plane-1.0" => entry_for(plane_zip))
    ENV["INTERSCRIPT_ML_CACHE"] = File.join(@tmp, "cache")

    expect { rababa("كتب", config: "ara-vocalized-nope") }
      .to raise_error(Interscript::ML::IMF::RegistryError, /unknown model id/)
  end

  it "keeps the legacy error for an unshaped key and never fetches a URL key" do
    ENV["INTERSCRIPT_ML_INDEX"] = write_index({})
    ENV["INTERSCRIPT_ML_CACHE"] = File.join(@tmp, "cache")

    expect { rababa("كتب", config: "999") }
      .to raise_error(Interscript::ExternalUtilError, /No rababa config registered under '999'/)
    expect { rababa("كتب", config: "https://example.invalid/model.onnx") }
      .to raise_error(Interscript::ExternalUtilError, /No rababa config registered under/)
  end

  it "runs a map's rababa funcall with a model-id config" do
    map_dir = File.join(@tmp, "maps")
    FileUtils.mkdir_p(map_dir)
    File.write(File.join(map_dir, "rababa-model-id-554.isc"), <<~ISC)
      system "t:rababa-model-id-554" {
      stage main {
        rababa config: "tiny-plane-1.0"
      }
      }
    ISC
    ENV["INTERSCRIPT_ML_INDEX"] = write_index("tiny-plane-1.0" => entry_for(plane_zip))
    ENV["INTERSCRIPT_ML_CACHE"] = File.join(@tmp, "cache")
    Interscript.load_path.unshift(map_dir)
    begin
      expect(Interscript.transliterate("rababa-model-id-554", "كتب")).to eq("كُتُبُ")
    ensure
      Interscript.load_path.delete(map_dir)
    end
  end
end
