# frozen_string_literal: true

# The engine behind the native extension is a cargo dependency, so the
# versions it compiles with come from this repository's Cargo.lock — see
# tools/native_lock_check.rb for why that needs a check.
namespace :native do
  desc "The engine's runtime dependencies resolve to the versions of the engine's own lock"
  task :lock_check do
    ruby File.expand_path("../tools/native_lock_check.rb", __dir__)
  end

  desc "Seed Cargo.lock from the engine's own lock at the pinned commit, adding the extension's packages"
  task :lock_seed do
    ruby File.expand_path("../tools/native_lock_check.rb", __dir__), "--seed"
  end
end
