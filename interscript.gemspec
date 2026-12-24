require_relative "lib/interscript/version"

Gem::Specification.new do |spec|
  spec.name = "interscript"
  spec.version = Interscript::VERSION
  spec.summary = "Interoperable script conversion systems"
  spec.description = "Interoperable script conversion systems."
  spec.authors = ["Ribose Inc."]
  spec.email = ["open.source@ribose.com"]

  spec.homepage = "https://www.interscript.com"
  spec.license = "BSD-3-Clause"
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
      "ext/**/*",
      # the vendored magnus the extension compiles against (vendor/magnus/VENDOR.md)
      "vendor/**/*",
      "docs/**/*",
      "README*",
      "LICENSE*",
      "*.gemspec",
      "Cargo.toml",
      "Cargo.lock"
    ].select { |f| File.file?(f) }
  end
  # A compiled engine never ships from a working tree: the platform gems
  # come from the cross build, the source gem compiles on install.
  spec.files.reject! { |f| f.include?("/target/") || f.start_with?("target/") }
  spec.files.reject! { |f| f =~ /\.(dll|so|dylib|bundle)\Z/ }
  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]

  # The native engine (Interscript::NativeEngine): the interscript-rs core
  # behind a magnus binding in ext/interscript_native. A source install
  # compiles it (it needs Rust); the platform gems carry it precompiled, one
  # binary per Ruby minor.
  spec.extensions = ["ext/interscript_native/extconf.rb"]

  spec.add_dependency "thor"
  spec.add_dependency "interscript-maps", "~> 3.0"
  spec.add_dependency "text"
  spec.add_dependency "parsanol", "~> 1.7"
  # JSON (the wasm engine's JSON reports, the JsonIR compiler, the JS
  # compiler's literals): the yeptris gem, not the stdlib json gem.
  spec.add_dependency "yeptris", "~> 0.6.114"
  # ext/interscript_native/extconf.rb builds through rb_sys/mkmf: a source
  # install resolves it before compiling (the platform gems carry none).
  spec.add_dependency "rb_sys", "~> 0.9.130"
  # The wasm engine's runtime (Interscript::WasmEngine) is opt-in, so its
  # wasmtime-rb runtime is a SOFT dependency: the gem installs without it and
  # the first use of WasmEngine says what to add (docs/wasm-engine.md).
  # The specs run against the 50.x line — wasmtime-rb bumps its major with
  # every wasmtime release and the vendored module's host surface follows it.
  spec.add_development_dependency "wasmtime", "~> 50.0"
  # rakelib/compile.rake builds on it (the native:<platform> tasks the cross
  # build runs)
  spec.add_development_dependency "rake-compiler"
end
