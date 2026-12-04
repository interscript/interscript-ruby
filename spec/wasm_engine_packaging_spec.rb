# frozen_string_literal: true

RSpec.describe "the wasmtime dependency" do
  it "is soft: declared for the specs only, never as a runtime dependency" do
    spec = Gem::Specification.load(File.expand_path("../interscript.gemspec", __dir__))
    expect(spec.runtime_dependencies.map(&:name)).not_to include("wasmtime")
    expect(spec.development_dependencies.map(&:name)).to include("wasmtime")
  end
end
