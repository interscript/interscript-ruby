# frozen_string_literal: true

# Shared wasm runtime for the embed specs: compiling the vendored module
# costs seconds, so every spec file draws from one process-wide instance
# instead of compiling per file. Tests use distinct map names; the
# WasmEngine's own runtime is separate (Interscript::WasmEngine.runtime).
module WasmSpecSupport
  # The ISC-WF-1 fixture maps (spec/interscript/fixtures/wf1): a base map
  # and a dependent one that needs it — a load-path directory.
  FIXTURES = File.expand_path("../interscript/fixtures/wf1", __dir__)
  WF1_BASE = File.read(File.join(FIXTURES, "wf1-base.isc"), encoding: "UTF-8")
  WF1_DEPENDENT = File.read(File.join(FIXTURES, "wf1-dependent.isc"), encoding: "UTF-8")

  # A minimal map: no dependencies, one stage, two rules, one test.
  TINY = <<~ISC
    system "WF1:tiny-Latn:Latn:2026" {
      tests { "aba" -> "bcb" }
      stage main {
        parallel {
          sub "a" "b"
          sub "b" "c"
        }
      }
    }
  ISC

  # Needs "tiny" (the dependency target) and aliases it.
  NEEDY = <<~ISC
    system "WF1:needy-Latn:Latn:2026" {
      dependency "tiny" as base
      stage main {
        run map.base.stage.main
        sub "c" "d"
      }
    }
  ISC

  def wasm_runtime
    # standard:disable Style/GlobalVars (spec-support global; deliberate process-level state)
    $wasm_spec_runtime ||= Interscript::Wasm::Runtime.new
    # standard:enable Style/GlobalVars
  end

  # A map name no other example uses: the runtime is shared across files.
  def unique_map_name(prefix)
    # standard:disable Style/GlobalVars (spec-support global; deliberate process-level state)
    $wasm_spec_seq = ($wasm_spec_seq || 0) + 1
    "#{prefix}-#{$wasm_spec_seq}"
    # standard:enable Style/GlobalVars
  end
end
