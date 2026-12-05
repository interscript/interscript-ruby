# frozen_string_literal: true

# The gem's native engine: ext/interscript_native, the interscript-rs core
# behind a magnus binding, loaded for Interscript::NativeEngine.
#
# The platform gems carry one binary per Ruby minor (lib/interscript_native/
# <minor>/): a binary built against Ruby 3.3 loaded on 3.4 but failed on
# 4.0. A source install — and `rake compile` — has a single binary,
# interscript_native/interscript_native.
begin
  require "interscript_native/#{RUBY_VERSION[/\d+\.\d+/]}/interscript_native"
rescue LoadError
  require "interscript_native/interscript_native"
end
