# frozen_string_literal: true

# The engine behind the gem's native extension (ext/interscript_native) is
# the `interscript` crate, a cargo dependency: the versions of everything it
# compiles come from THIS repository's Cargo.lock, not from the engine's. A
# fresh resolve once picked parsanol 1.5.44 against the engine's own 1.5.6 —
# a second engine. The lock is seeded from the engine's own lock, and this
# script fails unless every package our lock builds for the engine is a
# version the engine's own lock pins.
#
#   ruby tools/native_lock_check.rb          # the check (rake native:lock_check)
#   ruby tools/native_lock_check.rb --seed   # reseed after an engine bump (rake native:lock_seed)

require "fileutils"
require "json"
require "open3"

ENGINE = "interscript"
LOCK = "Cargo.lock"

def cargo(*args)
  out, err, status = Open3.capture3("cargo", *args)
  abort err unless status.success?
  out
end

# The engine's own lockfile, beside the manifest cargo resolved for us: the
# published crate ships it (so does a git checkout).
def engine_lock_path
  manifest = JSON.parse(cargo("metadata", "--format-version", "1"))["packages"]
    .find { |package| package["name"] == ENGINE }["manifest_path"]
  File.join(File.dirname(manifest), LOCK)
end

# name => the versions it is locked at (more than one for build helpers)
def lock_versions(path)
  File.read(path).scan(/\[\[package\]\]\nname = "([^"]+)"\nversion = "([^"]+)"/)
    .group_by(&:first).transform_values { |pairs| pairs.map(&:last).uniq }
end

if ARGV.include?("--seed")
  FileUtils.cp(engine_lock_path, LOCK)
  # re-resolve: the engine's versions are kept, the extension's are added
  cargo("metadata", "--format-version", "1")
end

# What this lock builds for the engine: "parsanol v1.5.6", ...
ours = cargo("tree", "--locked", "-p", ENGINE, "--edges", "normal", "--prefix", "none", "--format", "{p}")
  .scan(/^(\S+) v(\S+)/).uniq
engine = lock_versions(engine_lock_path)

drift = ours.reject { |name, version| engine.fetch(name, []).include?(version) }
unless drift.empty?
  abort ["#{drift.length} engine dependency version(s) are not what the engine's own lock pins:",
    *drift.map { |name, version| "#{name} #{version} (the engine's lock: #{engine.fetch(name, []).join(", ")})" }].join("\n")
end
puts "Cargo.lock: #{ours.length} engine runtime dependency versions, all pinned by the engine's own lock"
