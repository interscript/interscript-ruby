# The cross-gem build container (rb-sys-dock sets RUBY_TARGET) runs rake
# without bundler: the Gemfile's development gems are not installed there.
require "bundler/setup" unless ENV["RUBY_TARGET"]
require "bundler/gem_tasks"

begin
  require "rspec/core/rake_task"

  RSpec::Core::RakeTask.new(:spec)
rescue LoadError
  # rspec is a development gem; the cross-gem build container does not
  # install development gems.
end

# Shares its name with the native engine's `compile` (rakelib/compile.rake):
# rake merges the two, so a bare `rake compile` builds the engine and must
# not then run the map compiler without arguments.
task :compile, [:compiler, :target] do |t, args|
  next unless args[:compiler]

  require "interscript"

  compiler, ext = case args[:compiler]
  when "ruby"
    require "interscript/compiler/ruby"
    [Interscript::Compiler::Ruby, "rb"]
  when "javascript"
    require "interscript/compiler/javascript"
    [Interscript::Compiler::Javascript, "js"]
  when "python"
    require "interscript/compiler/python"
    [Interscript::Compiler::Python, "py"]
  when "json_ir"
    require "interscript/compiler/json_ir"
    [Interscript::Compiler::JsonIR, "json"]
  end

  FileUtils.mkdir_p(args[:target])

  maplist = {}

  maps = Interscript.maps
  maps = Interscript.exclude_maps(maps, compiler: compiler, platform: false)

  maps.each do |map|
    code = compiler.call(map).code
    File.write(args[:target] + "/" + map + "." + ext, code)
    maplist[map] = nil
  end

  Interscript.maps(libraries: true).each do |map|
    code = compiler.call(map).code
    File.write(args[:target] + "/" + map + "." + ext, code)
  end

  File.write(args[:target] + "/index.json", maplist.to_json) if args[:compiler] == "javascript"
end

task :generate_visualization_html do
  require "fileutils"
  require "interscript"
  require "interscript/visualize"

  FileUtils.rm_rf(dir = __dir__ + "/visualizations/")
  FileUtils.mkdir_p(dir)

  Interscript.maps.each do |map|
    html = Interscript::Visualize.call(map)
    File.write(dir + map + ".html", html)
  end
end

task :generate_metadata_json do
  require "fileutils"
  require "json"
  require "interscript"
  require "interscript/compiler/javascript"

  FileUtils.rm_rf(file = __dir__ + "/metadata.json")

  hash = Interscript.maps.map do |map|
    parsed_map = Interscript.parse(map)
    md = parsed_map.metadata.to_hash
    md["test"] = parsed_map.tests&.data&.first
    md["skip_js"] = Interscript.exclude_maps([map],
      compiler: Interscript::Compiler::Javascript,
      platform: false).empty?
    [map, md]
  end.to_h

  File.write(file, JSON.pretty_generate(hash))
end

task :generate_json do
  require "fileutils"
  require "json"
  require "interscript"

  FileUtils.rm_rf(dir = __dir__ + "/json/")
  FileUtils.mkdir_p(dir)

  (Interscript.maps + Interscript.maps(libraries: true)).each do |map|
    json = JSON.pretty_generate(Interscript.parse(map).to_hash)
    File.write(dir + map + ".json", json)
  end
end

task :generate_visualization_json do
  require "fileutils"
  require "interscript"
  require "json"
  require "interscript/visualize"

  FileUtils.rm_rf(dir = __dir__ + "/vis_json/")
  FileUtils.mkdir_p(dir)

  (Interscript.maps + Interscript.maps(libraries: true)).each do |map_name|
    map = Interscript.parse(map_name)
    map.stages.each do |stage_name, stage|
      json = JSON.pretty_generate(stage.to_visualization_array(map))
      File.write(dir + map_name + "_#{stage_name}.json", json)
    end
  end
end

task :generate_authority_json do
  require "interscript"
  require "json"
  require "iso-639-data"

  FileUtils.rm_rf(dir = __dir__ + "/auth_json/")
  FileUtils.mkdir_p(dir)

  %w[iso icao din].each do |auth|
    out = Interscript.maps.select do |map_name|
      map_name.start_with? "#{auth}-"
    end.sort.map do |map_name|
      map = Interscript.parse(map_name)
      tests = map.tests&.data&.first(2)&.transpose || []
      std, lang = map.metadata.data[:language].split(":")

      {
        lang: std.end_with?("-3") ? Iso639Data.iso_639_3[lang]["Ref_Name"] : Iso639Data.iso_639_2[lang]["eng"],
        isoName: map.metadata.data[:name],
        systemName: map_name,
        samples: tests[0] || [],
        english: [],
        result: []
      }
    end

    json = JSON.pretty_generate(out)
    File.write(dir + auth + ".json", json)
  end
end

task default: :spec

# bundler's release task aborts when the v* tag already exists; push the
# built gems directly (rubygems/release-gem exports the OIDC-derived key):
# the source gem, and every platform gem the cross build put in pkg/.
Rake::Task["release"].clear
task release: :build do
  require "interscript/version"
  gems = Dir["pkg/interscript-#{Interscript::VERSION}*.gem"].sort
  abort "pkg/ has no interscript #{Interscript::VERSION} gems" if gems.empty?
  gems.each { |gem| sh "gem push #{gem}" }
end
