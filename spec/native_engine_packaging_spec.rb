# frozen_string_literal: true

# The native engine is the gem's own (ext/interscript_native): a source
# install compiles it, and the platform gems carry it precompiled.
RSpec.describe "the native engine's packaging" do
  let(:root) { File.expand_path("..", __dir__) }
  let(:spec) { Gem::Specification.load(File.join(root, "interscript.gemspec")) }

  it "is built on a source install" do
    expect(spec.extensions).to eq(["ext/interscript_native/extconf.rb"])
  end

  it "ships everything a source install compiles it from" do
    %w[
      Cargo.toml
      Cargo.lock
      ext/interscript_native/Cargo.toml
      ext/interscript_native/extconf.rb
      ext/interscript_native/src/lib.rs
      lib/interscript_native.rb
    ].each { |path| expect(spec.files).to include(path) }
  end

  it "resolves rb_sys, which a source install builds it with" do
    expect(spec.runtime_dependencies.map(&:name)).to include("rb_sys")
  end

  it "never ships a compiled engine from a working tree" do
    expect(spec.files.grep(/\.(so|bundle|dylib|dll)\z/)).to be_empty
  end

  it "pins the engine to the commit PROVENANCE.md records" do
    manifest = File.read(File.join(root, "ext/interscript_native/Cargo.toml"))
    provenance = File.read(File.join(root, "ext/interscript_native/PROVENANCE.md"))
    rev = manifest[/rev = "([0-9a-f]{40})"/, 1]
    expect(rev).to be_a(String)
    expect(provenance).to include(rev)
  end
end
