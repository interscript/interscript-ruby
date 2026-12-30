# frozen_string_literal: true

# Native-engine parity over the rs golden capture (interscript-ruby#892).
#
# Replays rows of interscript-rs `tests/golden/isc-wf0.jsonl` — the
# cross-runtime contract, captured by `iscrs capture` (the native engine's
# own output) — through this gem's engines over the same map sources:
#
#   1. the magnus binding === golden, byte for byte;
#   2. the Regexp executor === golden (the engine being deprecated);
#   3. therefore the binding === Regexp — the parity the Ruby default flip
#      (ruby#893) rests on.
#
# The engine is the gem's own (ext/interscript_native); CI compiles it with
# `rake compile`. When it is not built — a checkout that has not, an engine
# that cannot load it, INTERSCRIPT_NATIVE=0 at install time — the examples
# skip.

require "interscript"
require "yeptris"

module NativeParity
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
  ENGINE_CACHE = {}

  module_function

  def native_available?
    Interscript::NativeEngine.available?
  end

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

# Strict: with the routing to the Regexp executor off, a fallback cannot
# pass for native output.
RSpec.describe "native-engine parity — the rs golden capture (#{NativeParity::FULL ? "FULL" : "recorded subset"})" do
  next unless NativeParity.native_available? && NativeParity.selected.any?

  around(:each) do |example|
    strict = Interscript::NativeEngine.strict
    Interscript::NativeEngine.strict = true
    example.run
  ensure
    Interscript::NativeEngine.strict = strict
  end

  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  NativeParity.maps.each do |map, rows|
    it "#{map}: #{rows.length} row(s) byte-identical on the native engine, Regexp and golden" do
      from_golden = []
      regexp_from_golden = []
      native_vs_regexp = []

      rows.each do |row|
        src = row["src"]
        native = NativeParity.outcome { Interscript.transliterate(map, src, NativeParity::ENGINE_CACHE, compiler: Interscript::NativeEngine) }
        regexp = NativeParity.outcome { Interscript.transliterate(map, src, NativeParity::ENGINE_CACHE, compiler: Interscript::Interpreter) }
        from_golden << "#{map}: #{src.inspect} -> #{NativeParity.show(native)} (golden #{row["out"].inspect})" if native != row["out"]
        regexp_from_golden << "#{map}: #{src.inspect} -> #{NativeParity.show(regexp)} (golden #{row["out"].inspect})" if regexp != row["out"]
        native_vs_regexp << "#{map}: #{src.inspect} native=#{NativeParity.show(native)} regexp=#{NativeParity.show(regexp)}" if native != regexp
      end

      puts format("\n[native-parity] %s: rows=%d native-vs-golden=%d regexp-vs-golden=%d native-vs-regexp=%d",
        map, rows.length, from_golden.length, regexp_from_golden.length, native_vs_regexp.length)

      expect(native_vs_regexp).to be_empty, "native and the Regexp executor disagree on #{native_vs_regexp.length} row(s):\n#{native_vs_regexp.first(20).join("\n")}"
      expect(regexp_from_golden).to be_empty, "the Regexp executor diverges from the golden on #{regexp_from_golden.length} row(s):\n#{regexp_from_golden.first(20).join("\n")}"
      expect(from_golden).to be_empty, "the native engine diverges from the golden on #{from_golden.length} row(s):\n#{from_golden.first(20).join("\n")}"
    end
  end

  RSpec.configure do |config|
    config.after(:suite) do
      elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1)
      puts "\n[native-parity] #{NativeParity::FULL ? "FULL" : "subset"}: rows=#{NativeParity.selected.length} " \
        "maps=#{NativeParity.maps.length} in #{elapsed}s"
    end
  end
end
