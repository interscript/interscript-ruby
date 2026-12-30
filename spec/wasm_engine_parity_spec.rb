# frozen_string_literal: true

# Wasm-engine parity over the rs golden capture (interscript-ruby#886).
#
# Replays rows of interscript-rs `tests/golden/isc-wf0.jsonl` — the
# cross-runtime contract, captured once by `iscrs capture` (the native rs
# engine's own output) — through BOTH engines this gem carries over the same
# map sources and requires, per row:
#
#   1. wasm === golden, byte for byte (the vendored module is pinned to the
#      native capture across the wasmtime boundary);
#   2. the Regexp executor === golden, byte for byte (the engine being
#      deprecated holds the same line);
#   3. therefore wasm === Regexp — the parity gate any deprecation or
#      removal of the Regexp executor rests on.
#
# Default run: the recorded subset — the first 20 rows of each of the 10
# parity maps (the rs harness's row set, interscript-ts parity-golden.test.ts).
# `PARITY_FULL=1` replays the whole capture (every map; 16 322 rows / 453
# maps at the time of writing) — the nightly `wasm-parity-full` workflow.
#
# Sources: the maps the gem resolves (`interscript-maps`, the GitHub
# Release artifact) — `INTERSCRIPT_MAPS_PATH` (path-separated directories)
# prepends others, e.g. an extracted release tarball. The golden file: the
# sibling `../interscript-rs` checkout, or `INTERSCRIPT_GOLDEN`. Absent
# golden or maps → the examples skip (the regular matrix carries the
# embed specs in spec/interscript/wasm/ instead).

require "interscript"
require "yeptris"

module WasmParity
  PARITY_MAPS = %w[
    iso-rus-Cyrl-Latn-9-2026
    alalc-ara-Arab-Latn-1997
    alalc-amh-Ethi-Latn-1997
    alalc-zho-Hani-Latn-2012
    bgnpcgn-ell-Grek-Latn-1962
    var-kor-Hang-Latn-mr-1939
    alalc-hye-Armn-Latn-2022
    un-mar-Deva-Latn-2016
    bgnpcgn-mkd-Cyrl-Latn-1981
    din-grc-Grek-Latn-31634-2011-t1
  ].freeze
  ROWS_PER_MAP = 20
  FULL = ENV["PARITY_FULL"] == "1"
  # The compiled-engine cache threaded through Interscript.transliterate:
  # one compile per map across the whole run, not one per row.
  ENGINE_CACHE = {}

  module_function

  def golden_path
    ENV["INTERSCRIPT_GOLDEN"] ||
      File.expand_path("../../interscript-rs/tests/golden/isc-wf0.jsonl", __dir__)
  end

  def rows
    @rows ||= begin
      path = golden_path
      File.exist?(path) ? File.readlines(path, chomp: true).reject(&:empty?).map { |l| Yeptris::JSON.load(l) } : nil
    end
  end

  # Golden file order: the recorded subset, or everything.
  def selected
    return [] unless rows

    per_map = Hash.new(0)
    rows.select do |row|
      FULL || (PARITY_MAPS.include?(row["map"]) && (per_map[row["map"]] += 1) <= ROWS_PER_MAP)
    end
  end

  def maps
    selected.group_by { |row| row["map"] }
  end

  # What an engine did with a row: the bytes, or the error class it raised.
  def outcome
    yield
  rescue StandardError, LoadError => e
    "\0error:#{e.class.name}"
  end

  def show(out)
    out.start_with?("\0error:") ? "throws #{out.delete_prefix("\0error:")}" : out.inspect
  end
end

ENV["INTERSCRIPT_MAPS_PATH"]&.split(File::PATH_SEPARATOR)&.each { |dir| Interscript.load_path.unshift(dir) }

RSpec.describe "wasm-engine parity — the rs golden capture (#{WasmParity::FULL ? "FULL" : "recorded subset"})" do
  next unless WasmParity.selected.any?

  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  WasmParity.maps.each do |map, rows|
    it "#{map}: #{rows.length} row(s) byte-identical on wasm, Regexp and golden" do
      from_golden = []
      regexp_from_golden = []
      wasm_vs_regexp = []

      rows.each do |row|
        src = row["src"]
        wasm = WasmParity.outcome { Interscript.transliterate(map, src, WasmParity::ENGINE_CACHE, compiler: Interscript::WasmEngine) }
        regexp = WasmParity.outcome { Interscript.transliterate(map, src, WasmParity::ENGINE_CACHE, compiler: Interscript::Interpreter) }
        from_golden << "#{map}: #{src.inspect} -> #{WasmParity.show(wasm)} (golden #{row["out"].inspect})" if wasm != row["out"]
        regexp_from_golden << "#{map}: #{src.inspect} -> #{WasmParity.show(regexp)} (golden #{row["out"].inspect})" if regexp != row["out"]
        wasm_vs_regexp << "#{map}: #{src.inspect} wasm=#{WasmParity.show(wasm)} regexp=#{WasmParity.show(regexp)}" if wasm != regexp
      end

      puts format("\n[wasm-parity] %s: rows=%d wasm-vs-golden=%d regexp-vs-golden=%d wasm-vs-regexp=%d",
        map, rows.length, from_golden.length, regexp_from_golden.length, wasm_vs_regexp.length)

      expect(wasm_vs_regexp).to be_empty, "wasm and the Regexp executor disagree on #{wasm_vs_regexp.length} row(s):\n#{wasm_vs_regexp.first(20).join("\n")}"
      expect(regexp_from_golden).to be_empty, "the Regexp executor diverges from the golden on #{regexp_from_golden.length} row(s):\n#{regexp_from_golden.first(20).join("\n")}"
      expect(from_golden).to be_empty, "the wasm engine diverges from the golden on #{from_golden.length} row(s):\n#{from_golden.first(20).join("\n")}"
    end
  end

  RSpec.configure do |config|
    config.after(:suite) do
      elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1)
      puts "\n[wasm-parity] #{WasmParity::FULL ? "FULL" : "subset"}: rows=#{WasmParity.selected.length} " \
        "maps=#{WasmParity.maps.length} in #{elapsed}s"
    end
  end
end
