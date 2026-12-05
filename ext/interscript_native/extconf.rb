# frozen_string_literal: true

# On engines that cannot load a magnus-built extension (JRuby has no C
# extensions; TruffleRuby cannot load this cdylib), or when
# INTERSCRIPT_NATIVE=0 is set at install time, emit a no-op Makefile so the
# ruby-platform gem still installs: Interscript::NativeEngine then raises a
# LoadError that says so, and the Regexp executor serves every call.
if ENV["INTERSCRIPT_NATIVE"] == "0" || RUBY_ENGINE != "ruby"
  File.write("Makefile", "all:\ninstall:\nclean:\n")
  reason = (RUBY_ENGINE == "ruby") ? "" : " on #{RUBY_ENGINE}"
  warn "interscript: skipping the native engine#{reason}"
  exit 0
end

require "mkmf"
require "rb_sys/mkmf"

# The binary lands as interscript_native/interscript_native — in the gem's
# extension directory for a source install, under lib/interscript_native/
# for `rake compile`. lib/interscript_native.rb requires it by that name;
# the platform gems carry one per Ruby minor instead.
create_rust_makefile("interscript_native/interscript_native")
