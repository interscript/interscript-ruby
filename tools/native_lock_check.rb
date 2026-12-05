# frozen_string_literal: true

# The engine behind the gem's native extension (ext/interscript_native) is
# the `interscript` crate, a cargo dependency: the versions of everything it
# compiles come from THIS repository's Cargo.lock, not from the engine's. A
# fresh resolve once picked parsanol 1.5.44 against the engine's own 1.5.6 —
# a second engine. The lock is seeded from the engine's own lock at the
# pinned commit, and this script fails unless the engine's runtime dependency
# tree here is the one the engine's own lock builds.
#
#   ruby tools/native_lock_check.rb          # the check (rake native:lock_check)
#   ruby tools/native_lock_check.rb --seed   # reseed after a pin bump (rake native:lock_seed)

require "json"
require "open3"
require "fileutils"

ENGINE = "interscript"
LOCK = "Cargo.lock"

def cargo(*args, dir: Dir.pwd)
  out, err, status = Dir.chdir(dir) { Open3.capture3("cargo", *args) }
  abort err unless status.success?
  out
end

def engine_dir
  manifest = JSON.parse(cargo("metadata", "--format-version", "1"))["packages"]
    .find { |package| package["name"] == ENGINE }["manifest_path"]
  File.dirname(manifest)
end

# The engine's runtime dependencies as a lock resolves them: "parsanol v1.5.6", ...
# `features` are the engine's own; this repository's dependency on it is
# declared without default features, and cargo takes feature flags only for
# workspace members. This lock is checked --locked; the engine's own is not,
# because a newer cargo re-resolves its optional graph without moving the
# versions that matter here.
def engine_tree(dir, strict:, features: [])
  locked = strict ? ["--locked"] : []
  cargo("tree", *locked, "-p", ENGINE, "--edges", "normal", "--prefix", "none", "--format", "{p}",
    *features, dir: dir).scan(/^(\S+ v\S+)/).flatten.uniq
end

if ARGV.include?("--seed")
  FileUtils.cp(File.join(engine_dir, LOCK), LOCK)
  # re-resolve: the engine's versions are kept, the extension's are added
  cargo("metadata", "--format-version", "1")
end

ours = engine_tree(Dir.pwd, strict: true)
engine = engine_tree(engine_dir, strict: false, features: ["--no-default-features"])

drift = ours - engine
unless drift.empty?
  abort ["#{drift.length} engine dependency version(s) are not what the engine's own lock builds:", *drift].join("\n")
end
puts "Cargo.lock: #{ours.length} engine runtime dependency versions, all built from the engine's own lock"
