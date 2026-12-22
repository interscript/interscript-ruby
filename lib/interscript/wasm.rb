require "json"

module Interscript
  # The wasmtime embed of the interscript-rs engine (the C ABI of
  # `src/capi.rs`, vendored as `wasm/engine_capi.wasm` — see
  # `wasm/PROVENANCE.md` for the build it came from). Two parts, one
  # responsibility each:
  #
  #   * {Runtime} — the C-ABI host: the import object, the memory contract,
  #     one method per `iscrs_*` export. No Interscript logic.
  #   * {Loader} — map resolution over `Interscript.locate`: the dependency
  #     closure of a map as ISC sources, dependencies first. No wasm.
  #
  # {Interscript::WasmEngine} composes them into the engine interface
  # (`compiler: Interscript::WasmEngine`).
  module Wasm
    # The vendored module. Shipped in the gem (see PROVENANCE.md next to it).
    # Frozen: a constant read from a non-main Ractor must be shareable.
    MODULE_PATH = File.expand_path("wasm/engine_capi.wasm", __dir__).freeze

    # A call on a runtime whose engine handle was released (#close).
    class ClosedError < StandardError; end
    # The module reached a wasm-bindgen JS import a host cannot satisfy
    # (`__wbindgen_throw`); the reference host surfaces it the same way.
    class HostError < StandardError; end

    autoload :Runtime, "interscript/wasm/runtime"
    autoload :Loader, "interscript/wasm/loader"
  end
end
