# frozen_string_literal: true

RSpec.describe "the interscript-native dependency" do
  it "is soft: the extension is not a runtime dependency while the engine is opt-in" do
    spec = Gem::Specification.load(File.expand_path("../interscript.gemspec", __dir__))
    expect(spec.runtime_dependencies.map(&:name)).not_to include("interscript-native")
  end
end
