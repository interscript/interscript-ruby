# frozen_string_literal: true

# The native engine's tasks. `rake compile` builds it for the running Ruby
# into lib/interscript_native/; inside the cross build (rb-sys-dock sets
# RUBY_TARGET) only the target's tasks exist — rake-compiler's host tasks
# share the binary's path with a single-Ruby cross build, and the platform
# gem would then depend on a compile with the host's linker. Without cargo
# the tasks are simply not defined.
cargo_on_path = ENV["PATH"].split(File::PATH_SEPARATOR).any? { |dir| File.executable?(File.join(dir, "cargo")) }
if cargo_on_path
  require "rb_sys/extensiontask"

  ENV["RAKE_EXTENSION_TASK_NO_NATIVE"] = "true" if ENV["RUBY_TARGET"]

  class NativeGemExtensionTask < RbSys::ExtensionTask
    # rake-compiler passes (for_platform, ruby_ver) and, since 1.3.4, the
    # rbconfig file path as a third argument.
    def define_compile_tasks(for_platform = nil, ruby_ver = RUBY_VERSION, *_rest)
      super unless for_platform.nil? && ENV["RUBY_TARGET"]
    end
  end

  gemspec = Gem::Specification.load(File.expand_path("../interscript.gemspec", __dir__))

  # The platform gems carry one binary per Ruby minor under
  # lib/interscript_native/<minor>/ (lib/interscript_native.rb loads the
  # running Ruby's): a binary built against Ruby 3.3 loaded on 3.4 but
  # failed on 4.0. rake-compiler stamps each gem with the Ruby range it was
  # built for.
  NativeGemExtensionTask.new("interscript_native", gemspec) do |ext|
    ext.lib_dir = "lib/interscript_native"

    # The vendored magnus is a compile-time input of the source gem; a
    # platform gem carries the built binaries only (the license stays).
    ext.cross_compiling do |spec|
      spec.files.reject! { |f| f.start_with?("vendor/") && !f.end_with?("LICENSE") }
    end
  end
end
