require_relative "lib/interscript/version"

Gem::Specification.new do |spec|
  spec.name = "interscript"
  spec.version = Interscript::VERSION
  spec.summary = "Interoperable script conversion systems"
  spec.description = "Interoperable script conversion systems."
  spec.authors = ["Ribose Inc."]
  spec.email = ["open.source@ribose.com"]

  spec.homepage = "https://www.interscript.com"
  spec.license = "BSD-2-Clause"
  spec.required_ruby_version = ">= 3.3.0"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "https://github.com/interscript/interscript-ruby"
  spec.metadata["changelog_uri"] = "https://github.com/interscript/interscript-ruby/releases"
  spec.metadata["bug_tracker_uri"] = "https://github.com/interscript/interscript-ruby/issues"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir.chdir(__dir__) do
    Dir[
      "lib/**/*",
      "exe/**/*",
      "docs/**/*",
      "README*",
      "LICENSE*",
      "*.gemspec"
    ].select { |f| File.file?(f) }
  end
  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]

  spec.add_dependency "thor"
  spec.add_dependency "interscript-maps", "~> 3.0"
  spec.add_dependency "text"
  spec.add_dependency "parsanol", ">= 1.5.1", "< 2"
  # The wasm engine's runtime (Interscript::WasmEngine): precompiled gems
  # for x86_64-linux, x86_64-linux-musl, aarch64-linux, aarch64-linux-musl,
  # arm64-darwin, x64-mingw-ucrt and aarch64-mingw-ucrt (Ruby >= 3.3,
  # < 4.1), source build (`ruby` platform) elsewhere — see docs/wasm-engine.md.
  # Pinned to the 50.x line: wasmtime-rb bumps its major with every
  # wasmtime release and the vendored module's host surface follows it.
  spec.add_dependency "wasmtime", "~> 50.0"
end
