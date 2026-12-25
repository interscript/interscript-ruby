source "https://rubygems.org"

gemspec

# The platform gems are cross-built inside rb-sys-dock's container, which
# sets RUBY_TARGET and runs `bundle install` with this Gemfile. None of the
# optional development groups below are needed there.
cross_build = ENV.key?("RUBY_TARGET")

gem "rake", "~> 13.0"
gem "rspec", "~> 3.13"
# parsanol 1.8.21.3's platform gems admit Ruby 4.1 but carry no 4.1 native
# binary (parsanol#736), so on 4.1 they run the FFI tier, which reports
# parse errors without the magnus tier's expected-set detail
# (parsanol#752) — interscript's parser spec then fails. On 4.1 build
# parsanol's native extension from source against the running Ruby
# (magnus tier; 518/518 on 4.1.0) until a 4.1 native platform gem ships.
gem "parsanol", "~> 1.7", force_ruby_platform: true if RUBY_VERSION.start_with?("4.1.")
# The ISC YAML bridge (lib/interscript/isc/yaml_bridge.rb) hard-requires
# lutaml/model; the round-trip specs exercise it. Dev-only here — the
# gemspec does not declare it (owner decision; the autoload fails
# without it).
gem "lutaml-model"

if File.exist?("../maps")
  gem "interscript-maps", path: "../maps"
else
  gem "interscript-maps"
end

# The neural layer (Interscript::ML) - optional at runtime, loaded for specs
unless cross_build
  group :ml do
    gem "rubyzip"
    gem "onnxruntime"
  end
end

gem "regexp_parser"

unless cross_build || ENV["SKIP_JS"]
  group :jsexec do
    gem "mini_racer"
  end
end

unless cross_build || ENV["SKIP_PYTHON"]
  group :pyexec do
    gem "pycall"
  end
end

unless cross_build
  group :rababa do
    gem "rababa", "~> 0.1.1"
  end
end

gem "pry"
gem "iso-639-data"
gem "iso-15924"

gem "simplecov", require: false, group: :test
gem "standard", group: :development, require: false
