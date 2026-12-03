# frozen_string_literal: true

require "digest"
require "interscript"
require "support/wasm_runtime"

# The vendored module is pinned: the bytes in the gem are the bytes the
# PROVENANCE records. A rebuilt or edited module cannot ship silently.
RSpec.describe "the vendored engine_capi.wasm" do
  include WasmSpecSupport

  root = File.expand_path("../../..", __dir__)
  provenance = File.read(File.join(root, "lib/interscript/wasm/PROVENANCE.md"))
  sha = provenance[/^\| sha256 \| `([0-9a-f]{64})` \|$/, 1]
  size = provenance[/^\| size \| ([\d ]+) bytes \|$/, 1]
  commit = provenance[/^\| source commit \| `([0-9a-f]{40})`/, 1]
  version = provenance[/^\| crate version \(`iscrs_version`\) \| `([^`]+)` \|$/, 1]

  it "is recorded in PROVENANCE.md with a commit, a version, a size and a sha256" do
    expect(commit).to match(/\A[0-9a-f]{40}\z/)
    expect(version).to match(/\A\d+\.\d+\.\d+\z/)
    expect(size).to match(/\A[\d ]+\z/)
    expect(sha).to match(/\A[0-9a-f]{64}\z/)
  end

  it "is the recorded bytes (size and sha256)" do
    path = Interscript::Wasm::MODULE_PATH
    expect(File.size(path)).to eq(size.delete(" ").to_i)
    expect(Digest::SHA256.file(path).hexdigest).to eq(sha)
  end

  it "ships in the gem" do
    files = Gem::Specification.load(File.join(root, "interscript.gemspec")).files
    expect(files).to include("lib/interscript/wasm/engine_capi.wasm", "lib/interscript/wasm/PROVENANCE.md")
  end

  it "reports the recorded crate version through the C ABI" do
    expect(wasm_runtime.version).to eq(version)
  end
end
