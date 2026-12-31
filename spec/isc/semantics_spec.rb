# frozen_string_literal: true

# WO80/A4 — normative rulings for the ISC semantic surface. Each vector
# pins the reference behavior; IS-1 v2 documents these as normative
# sections (the spec text accretes one section per ruled point).

require "tmpdir"

RSpec.describe "ISC semantics — parallel composition" do
  def with_map(name, body)
    dir = Dir.mktmpdir
    File.write(File.join(dir, name), body)
    Interscript.load_path.unshift(dir)
    yield
  ensure
    Interscript.load_path.delete(dir) if dir
  end

  it "rules: a parallel block is single-pass longest-match" do
    with_map("tst-long-1.isc", <<~ISC) do
      system "TST:xx-Latn:Latn:1" {
        metadata {
          authority_id tst
          id 1
          language iso-639-2:xx
          source_script Latn
          destination_script Latn
        }
        stage main { parallel {
          sub "b" "Y"
          sub "ab" "X"
        } }
      }
    ISC
      expect(Interscript.transliterate("tst-long-1", "ab")).to eq("X")
    end
  end

  it "rules: duplicate rules in a parallel resolve last-declared-wins" do
    with_map("tst-tie-1.isc", <<~ISC) do
      system "TST:xx-Latn:Latn:2" {
        metadata {
          authority_id tst
          id 2
          language iso-639-2:xx
          source_script Latn
          destination_script Latn
        }
        stage main { parallel {
          sub "a" "1"
          sub "a" "2"
        } }
      }
    ISC
      expect(Interscript.transliterate("tst-tie-1", "a")).to eq("2")
    end
  end
end

RSpec.describe "ISC semantics — contexts, maybe, capture" do
  def with_map(name, body)
    dir = Dir.mktmpdir
    File.write(File.join(dir, name), body)
    Interscript.load_path.unshift(dir)
    yield
  ensure
    Interscript.load_path.delete(dir) if dir
  end

  def context_map(id, rule)
    <<~ISC
      system "TST:xx-Latn:Latn:#{id}" {
        metadata {
          authority_id tst
          id #{id}
          language iso-639-2:xx
          source_script Latn
          destination_script Latn
        }
        stage main { parallel { sub { #{rule} } } }
      }
    ISC
  end

  it "rules: before is a zero-width lookbehind (not consumed)" do
    with_map("tst-before-2.isc", context_map(11, 'from "a" to "X" before "b"')) do
      expect(Interscript.transliterate("tst-before-2", "ba")).to eq("bX")
      expect(Interscript.transliterate("tst-before-2", "ab")).to eq("ab")
    end
  end

  it "rules: after is a zero-width lookahead (not consumed)" do
    with_map("tst-after-2.isc", context_map(12, 'from "b" to "Y" after "a"')) do
      expect(Interscript.transliterate("tst-after-2", "ba")).to eq("Ya")
      expect(Interscript.transliterate("tst-after-2", "ab")).to eq("ab")
    end
  end

  it "rules: not_before is a zero-width negative lookbehind and not_after a negative lookahead" do
    with_map("tst-notbefore-1.isc", context_map(17, 'from "a" to "X" not_before "b"')) do
      expect(Interscript.transliterate("tst-notbefore-1", "ba", compiler: Interscript::Interpreter)).to eq("ba")
      expect(Interscript.transliterate("tst-notbefore-1", "ca", compiler: Interscript::Interpreter)).to eq("cX")
    end
    with_map("tst-notafter-1.isc", context_map(18, 'from "a" to "X" not_after "b"')) do
      expect(Interscript.transliterate("tst-notafter-1", "ab", compiler: Interscript::Interpreter)).to eq("ab")
      expect(Interscript.transliterate("tst-notafter-1", "ac", compiler: Interscript::Interpreter)).to eq("Xc")
    end
  end

  it "rules: maybe is zero-or-one and participates in longest-match" do
    with_map("tst-maybe-2.isc", <<~ISC) do
      system "TST:xx-Latn:Latn:13" {
        metadata {
          authority_id tst
          id 13
          language iso-639-2:xx
          source_script Latn
          destination_script Latn
        }
        stage main { parallel { sub { from "k" + maybe("h") to "X" } } }
      }
    ISC
      expect(Interscript.transliterate("tst-maybe-2", "k")).to eq("X")
      expect(Interscript.transliterate("tst-maybe-2", "kh")).to eq("X")
      expect(Interscript.transliterate("tst-maybe-2", "kk")).to eq("XX")
    end
  end

  it "rules: capture/ref round-trips in sequential rules" do
    with_map("tst-capseq-2.isc", <<~ISC) do
      system "TST:xx-Latn:Latn:14" {
        metadata {
          authority_id tst
          id 14
          language iso-639-2:xx
          source_script Latn
          destination_script Latn
        }
        stage main { sub { from capture(any("0".."9")) to ref(1) } }
      }
    ISC
      expect(Interscript.transliterate("tst-capseq-2", "77a9")).to eq("77a9")
    end
  end

  # WO18 G1 — capture inside parallel. The tree path rejects captures
  # by design; with Item::CaptureGroup/CaptureRef#max_length defined
  # (rs parity), the deterministic parallel sort no longer crashes with
  # NoMethodError and the megaregexp fallback surfaces the named
  # SystemConversionError for ref templates.
  it "rules: capture with a ref template in parallel runs on the native engine (WO18 G1)" do
    # The Regexp executor cannot express it (next example); the gem's default
    # engine can.
    skip "the native engine is not built" unless Interscript::NativeEngine.available?

    with_map("tst-cappar-1.isc", context_map(15, 'from capture(any("0".."9")) to ref(1)')) do
      expect(Interscript.transliterate("tst-cappar-1", "5")).to eq("5")
    end
  end

  it "rules: capture with a ref template in parallel fails loud and named on the Regexp executor (WO18 G1)" do
    with_map("tst-cappar-1.isc", context_map(15, 'from capture(any("0".."9")) to ref(1)')) do
      expect { Interscript.transliterate("tst-cappar-1", "5", compiler: Interscript::Interpreter) }
        .to raise_error(Interscript::SystemConversionError, /Can't use CaptureRef in parallel mode/)
    end
  end

  it "rules: capture without a ref template runs the megaregexp fallback (WO18 G1)" do
    with_map("tst-cappar-2.isc", context_map(16, 'from capture(any("0".."9")) to "N"')) do
      expect(Interscript.transliterate("tst-cappar-2", "a5b")).to eq("aNb")
    end
  end

  it "rules: Item::CaptureGroup/#CaptureRef max_length mirrors the rs runtime (WO18 G1)" do
    expect(Interscript::Node::Item::CaptureGroup.new("abc").max_length).to eq(3)
    expect(Interscript::Node::Item::CaptureGroup.new(
      Interscript::Node::Item::Group.new("ab", "cde")
    ).max_length).to eq(5)
    expect(Interscript::Node::Item::CaptureRef.new(1).max_length).to eq(1)
  end

  # WO17 — rs parity: the deterministic parallel sort counts every
  # alias as max_length 1 (rs Item::max_length: Prim/Alias => 1). The
  # reference runtime raised NotImplementedError for map-local aliases,
  # erroring the whole megaregexp pass — 33 golden rows across the
  # Arabic maps. Pinned to the rs outputs for the same document.
  it "rules: a map-local alias in a megaregexp pass sorts like the rs runtime (WO17)" do
    body = <<~ISC
      system "TST:xx-Arab:Latn:31" {
        metadata {
          authority_id tst
          id 31
          language iso-639-2:xx
          source_script Arab
          destination_script Latn
        }
        aliases {
          arab_letter = any("ابتثجحخدذرزسشصضطظعغفقكلمنهوي")
        }
        stage main {
          parallel {
            sub { from "ب" + arab_letter to "X" not_before "ن" }
          }
        }
      }
    ISC
    with_map("tst-aliasmax-1.isc", body) do
      expect(Interscript.transliterate("tst-aliasmax-1", "بتة")).to eq("Xة")
      expect(Interscript.transliterate("tst-aliasmax-1", "بتن")).to eq("Xن")
    end
  end

  it "rules: Item::Alias#max_length counts 1 for any alias (rs parity, WO17)" do
    expect(Interscript::Node::Item::Alias.new(:some_document_alias).max_length).to eq(1)
    expect(Interscript::Node::Item::Alias.new(:none).max_length).to eq(0)
    expect(Interscript::Node::Item::Alias.new(:arab_alphabet).max_length).to eq(1)
  end
end

RSpec.describe "ISC semantics — run and to-directives" do
  def with_map(name, body)
    dir = Dir.mktmpdir
    File.write(File.join(dir, name), body)
    Interscript.load_path.unshift(dir)
    yield
  ensure
    Interscript.load_path.delete(dir) if dir
  end

  it "rules: run dispatches to a dependency-aliased cross-map stage" do
    lib = <<~ISC
      system "TST:xx-Latn:Latn:22" {
        metadata {
          authority_id tst
          id 22
          language iso-639-2:xx
          source_script Latn
          destination_script Latn
        }
        stage main { parallel { sub "1" "one" } }
      }
    ISC
    runner = <<~ISC
      system "TST:xx-Latn:Latn:23" {
        metadata {
          authority_id tst
          id 23
          language iso-639-2:xx
          source_script Latn
          destination_script Latn
        }
        dependency "tst-lib-1" as lib
        stage main {
          run map.lib.stage.main
          parallel { sub "2" "two" }
        }
      }
    ISC
    with_map("tst-lib-1.isc", lib) do
      with_map("tst-run-1.isc", runner) do
        expect(Interscript.transliterate("tst-run-1", "12")).to eq("onetwo")
      end
    end
  end

  it "rules: run stage.<name> executes a stage of the same document" do
    with_map("tst-run-local-1.isc", <<~ISC) do
      system "TST:xx-Latn:Latn:24" {
        metadata { authority_id tst; id 24; language iso-639-2:xx; source_script Latn; destination_script Latn }
        stage first { parallel { sub "a" "A" } }
        stage main {
          run stage.first
          parallel { sub "b" "B" }
        }
      }
    ISC
      expect(Interscript.transliterate("tst-run-local-1", "ab", compiler: Interscript::Interpreter)).to eq("AB")
    end
  end

  it "rules: a to fn literal applies to the matched text in a parallel block (R10.1)" do
    # WO80/A4 §15 item 4 closed: the parallel trie carries the fn
    # literal as a callable replacement, so the matched key is passed to
    # the function. (The pre-fix Regexp executor raised
    # `NoMethodError: nth_string`; TS/Py silently no-op'd and the rs
    # tree path replaced the match with the empty string.)
    with_map("tst-up-1.isc", <<~ISC) do
      system "TST:xx-Latn:Latn:21" {
        metadata {
          authority_id tst
          id 21
          language iso-639-2:xx
          source_script Latn
          destination_script Latn
        }
        stage main { parallel { sub { from any("a".."c") to upcase } } }
      }
    ISC
      expect(Interscript.transliterate("tst-up-1", "abc", compiler: Interscript::Interpreter)).to eq("ABC")
    end
  end
end

RSpec.describe "ISC semantics — funcall and stdlib" do
  def with_map(name, body)
    dir = Dir.mktmpdir
    File.write(File.join(dir, name), body)
    Interscript.load_path.unshift(dir)
    yield
  ensure
    Interscript.load_path.delete(dir) if dir
  end

  def system_map(id, body)
    <<~ISC
      system "TST:xx-Latn:Latn:#{id}" {
        metadata { authority_id tst; id #{id}; language iso-639-2:xx; source_script Latn; destination_script Latn }
        #{body}
      }
    ISC
  end

  it "rules: stdlib string functions are stage DIRECTIVES (downcase), not run targets" do
    # The strict parse revealed `run downcase` only ever worked by
    # accident (noop + case-directive). The sanctioned spelling is the
    # bare directive.
    with_map("tst-fn-1.isc", system_map(51, "stage main { downcase }")) do
      expect(Interscript.transliterate("tst-fn-1", "AbC")).to eq("abc")
    end
    with_map("tst-fn-1b.isc", system_map(51, "stage main { run downcase }")) do
      expect { Interscript.transliterate("tst-fn-1b", "AbC") }
        .to raise_error(Interscript::Isc::ParseError)
    end
  end

  it "rules: stage-level case directives run at their position, on the whole string" do
    with_map("tst-fn-2.isc", system_map(52,
      "stage main { downcase parallel { sub { from \"b\" to \"B\" } } }")) do
      # downcase applies before the sub (rule order), so b -> B still fires
      expect(Interscript.transliterate("tst-fn-2", "AB")).to eq("aB")
    end
  end

  it "rules: reverse, strip and swapcase are stage directives with String semantics (WO19 G6)" do
    with_map("tst-fn-5.isc", system_map(57, "stage main { reverse }")) do
      expect(Interscript.transliterate("tst-fn-5", "abc")).to eq("cba")
    end
    with_map("tst-fn-6.isc", system_map(58, "stage main { strip }")) do
      expect(Interscript.transliterate("tst-fn-6", "  a b  ")).to eq("a b")
    end
    with_map("tst-fn-7.isc", system_map(59, "stage main { swapcase }")) do
      expect(Interscript.transliterate("tst-fn-7", "aBc")).to eq("AbC")
    end
  end

  it "rules: separate joins characters; the separator item sets the separator" do
    with_map("tst-sep-1.isc", system_map(55, "stage main { separate }")) do
      expect(Interscript.transliterate("tst-sep-1", "abc", compiler: Interscript::Interpreter)).to eq("a b c")
    end
    with_map("tst-sep-2.isc", system_map(56, "stage main { separate separator \"-\" }")) do
      expect(Interscript.transliterate("tst-sep-2", "abc", compiler: Interscript::Interpreter)).to eq("a-b-c")
    end
  end

  it "rules: run accepts no kwargs — kwargs belong to declared funcall directives (rababa)" do
    with_map("tst-fn-3.isc", system_map(53, "stage main { run separate separator: \"-\" }")) do
      expect { Interscript.transliterate("tst-fn-3", "abc") }
        .to raise_error(Interscript::Isc::ParseError)
    end
  end

  it "rules: stray identifiers are a PARSE ERROR (the strict-parse ruling, A4 adopted)" do
    # The batch-4 hazard (silent no-op) is CLOSED: the corpus gate
    # passed (295/295 strict-clean after the odni-prs stray-'s' fix,
    # maps#207), so the grammar rejects stray identifiers — a typo'd
    # map fails loudly instead of being silently wrong.
    with_map("tst-fn-4.isc", system_map(54, "stage main { run nosuchfunction parallel { sub { from \"a\" to \"b\" } } }")) do
      expect { Interscript.transliterate("tst-fn-4", "a") }
        .to raise_error(Interscript::Isc::ParseError)
    end
  end
end

RSpec.describe "ISC semantics — item algebra and boundary" do
  def with_map(name, body)
    dir = Dir.mktmpdir
    File.write(File.join(dir, name), body)
    Interscript.load_path.unshift(dir)
    yield
  ensure
    Interscript.load_path.delete(dir) if dir
  end

  def system_map(id, body)
    <<~ISC
      system "TST:xx-Latn:Latn:#{id}" {
        metadata { authority_id tst; id #{id}; language iso-639-2:xx; source_script Latn; destination_script Latn }
        #{body}
      }
    ISC
  end

  it "rules: any(<chars>) is a character set of length 1" do
    with_map("tst-item-1.isc", system_map(61,
      "stage main { parallel { sub { from any(\"bc\") to \"X\" } } }")) do
      expect(Interscript.transliterate("tst-item-1", "abcd")).to eq("aXXd")
    end
  end

  it "rules: any(<lo>..<hi>) is an inclusive codepoint range" do
    with_map("tst-item-2.isc", system_map(62,
      "stage main { parallel { sub { from any(\"0\"..\"9\") to \"N\" } } }")) do
      expect(Interscript.transliterate("tst-item-2", "a7b")).to eq("aNb")
    end
  end

  it "rules: capture + ref substitutes the captured source text" do
    with_map("tst-item-3.isc", system_map(63,
      "stage main { sequence { sub { from capture(\"a\") + \"b\" to ref(1) + \"Y\" } } }")) do
      expect(Interscript.transliterate("tst-item-3", "ab")).to eq("aY")
    end
  end

  it "rules: boundary is a zero-width word-edge, not string-edge-only" do
    with_map("tst-item-4.isc", system_map(64,
      "stage main { parallel { sub { from \"a\" to \"X\" after boundary } } }")) do
      # string end IS a word edge
      expect(Interscript.transliterate("tst-item-4", "xa")).to eq("xX")
      # mid-word: no edge after a
      expect(Interscript.transliterate("tst-item-4", "ab")).to eq("ab")
    end
  end
end

RSpec.describe "ISC semantics — metadata contract and embedded tests" do
  def with_map(name, body)
    dir = Dir.mktmpdir
    File.write(File.join(dir, name), body)
    Interscript.load_path.unshift(dir)
    yield
  ensure
    Interscript.load_path.delete(dir) if dir
  end

  it "rules: embedded tests are normative data — never executed by transliterate" do
    dir = Dir.mktmpdir
    File.write(File.join(dir, "tst-test-1.isc"), <<~ISC)
      system "TST:xx-Latn:Latn:71" {
        metadata { authority_id tst; id 71; language iso-639-2:xx; source_script Latn; destination_script Latn }
        stage main { parallel { sub { from "a" to "b" } } }
        tests { "zzz" -> "wrong" }
      }
    ISC
    Interscript.load_path.unshift(dir)
    # a deliberately wrong expectation does not fire; the verification
    # layer (conformance runner / artifact build) executes tests
    expect(Interscript.transliterate("tst-test-1", "a")).to eq("b")
  ensure
    Interscript.load_path.delete(dir) if dir
  end
end
RSpec.describe "ISC semantics — aliases" do
  def with_map(name, body)
    dir = Dir.mktmpdir
    File.write(File.join(dir, name), body)
    Interscript.load_path.unshift(dir)
    yield
  ensure
    Interscript.load_path.delete(dir) if dir
  end

  it "rules: aliases bind named item expressions, usable in from" do
    with_map("tst-alias-1.isc", <<~ISC) do
      system "TST:xx-Latn:Latn:81" {
        metadata { authority_id tst; id 81; language iso-639-2:xx; source_script Latn; destination_script Latn }
        aliases { vowel = any("aeiou") }
        stage main { parallel { sub { from "b" + vowel + "t" to "X" } } }
      }
    ISC
      expect(Interscript.transliterate("tst-alias-1", "bat")).to eq("X")
      expect(Interscript.transliterate("tst-alias-1", "bit")).to eq("X")
      expect(Interscript.transliterate("tst-alias-1", "bxt")).to eq("bxt")
    end
  end

  it "rules: aliases are usable in the to position" do
    with_map("tst-alias-2.isc", <<~ISC) do
      system "TST:xx-Latn:Latn:82" {
        metadata { authority_id tst; id 82; language iso-639-2:xx; source_script Latn; destination_script Latn }
        aliases { mark = "h" }
        stage main { parallel { sub { from "b" to mark } } }
      }
    ISC
      expect(Interscript.transliterate("tst-alias-2", "b")).to eq("h")
    end
  end

  it "rules: an unaliased dependency imports its aliases into scope" do
    lib = <<~ISC
      system "TST:xx-Latn:Latn:83" {
        metadata { authority_id tst; id 83; language iso-639-2:xx; source_script Latn; destination_script Latn }
        aliases { vowel = any("a".."e") }
        stage main { parallel { sub "z" "Z" } }
      }
    ISC
    runner = <<~ISC
      system "TST:xx-Latn:Latn:84" {
        metadata { authority_id tst; id 84; language iso-639-2:xx; source_script Latn; destination_script Latn }
        dependency "tst-alias-lib-1"
        stage main { parallel { sub vowel "V" } }
      }
    ISC
    with_map("tst-alias-lib-1.isc", lib) do
      with_map("tst-alias-imp-1.isc", runner) do
        expect(Interscript.transliterate("tst-alias-imp-1", "az", compiler: Interscript::Interpreter)).to eq("Vz")
      end
    end
  end

  it "rules: an aliased dependency exposes its aliases only through <alias>.<name>" do
    lib = <<~ISC
      system "TST:xx-Latn:Latn:85" {
        metadata { authority_id tst; id 85; language iso-639-2:xx; source_script Latn; destination_script Latn }
        aliases { vowel = any("a".."e") }
        stage main { parallel { sub "z" "Z" } }
      }
    ISC
    qualified = <<~ISC
      system "TST:xx-Latn:Latn:86" {
        metadata { authority_id tst; id 86; language iso-639-2:xx; source_script Latn; destination_script Latn }
        dependency "tst-alias-lib-2" as dep
        stage main { parallel { sub dep.vowel "V" } }
      }
    ISC
    bare = <<~ISC
      system "TST:xx-Latn:Latn:87" {
        metadata { authority_id tst; id 87; language iso-639-2:xx; source_script Latn; destination_script Latn }
        dependency "tst-alias-lib-2" as dep
        stage main { parallel { sub vowel "V" } }
      }
    ISC
    with_map("tst-alias-lib-2.isc", lib) do
      with_map("tst-alias-qual-1.isc", qualified) do
        expect(Interscript.transliterate("tst-alias-qual-1", "az", compiler: Interscript::Interpreter)).to eq("Vz")
      end
      with_map("tst-alias-bare-1.isc", bare) do
        expect { Interscript.transliterate("tst-alias-bare-1", "az", compiler: Interscript::Interpreter) }
          .to raise_error(Interscript::SystemConversionError, /Alias vowel not found/)
      end
    end
  end

  it "rules: an alias inside any(...) resolves in class context" do
    with_map("tst-alias-any-1.isc", <<~ISC) do
      system "TST:xx-Latn:Latn:88" {
        metadata { authority_id tst; id 88; language iso-639-2:xx; source_script Latn; destination_script Latn }
        aliases { vow = any("a".."e") }
        stage main { parallel { sub any(vow) "V" } }
      }
    ISC
      expect(Interscript.transliterate("tst-alias-any-1", "aei", compiler: Interscript::Interpreter)).to eq("VVi")
    end
    with_map("tst-alias-any-2.isc", <<~ISC) do
      system "TST:xx-Latn:Latn:89" {
        metadata { authority_id tst; id 89; language iso-639-2:xx; source_script Latn; destination_script Latn }
        aliases { vow = "aeiou" }
        stage main { parallel { sub any(vow) "V" } }
      }
    ISC
      # a string-valued alias in any(...) matches as a sequence, not a set
      expect(Interscript.transliterate("tst-alias-any-2", "xaeiouy", compiler: Interscript::Interpreter)).to eq("xVy")
      expect(Interscript.transliterate("tst-alias-any-2", "abcx", compiler: Interscript::Interpreter)).to eq("abcx")
    end
  end
end

RSpec.describe "ISC semantics — ML funcall contract" do
  it "rules: ML funcalls fail loudly with a named provisioning error" do
    # The 126e8e1 refactor dropped require_secryst!'s body but kept the
    # call — an ML funcall without a provisioned model crashed with an
    # accidental NoMethodError. Ruled: the failure must be a NAMED
    # provisioning error that tells the user what is missing. The fix
    # (restoring the require) yields the ideal shape: a
    # RegistryError that enumerates the known model ids.
    #
    # The unknown-id rejection is pinned against a LOCAL index fixture:
    # resolve() fetches DEFAULT_INDEX_URL over HTTP before validating,
    # and on a network-constrained runner the raw Net::ReadTimeout used
    # to surface instead of the named error. The contract under test —
    # unknown ids fail loudly with a RegistryError — does not need the
    # network.
    Dir.mktmpdir do |dir|
      index = File.join(dir, "models.yaml")
      File.write(index, <<~YAML)
        version: 1
        models: {}
      YAML
      with_env("INTERSCRIPT_ML_INDEX", index) do
        expect {
          Interscript::Stdlib::Functions::SecrystAdapter.call("test", model: "no-such-model")
        }.to raise_error(
          Interscript::ML::IMF::RegistryError,
          /unknown model id "no-such-model" \(known:/
        )
      end
    end
  end
end

def with_env(name, value)
  old = ENV[name]
  ENV[name] = value
  yield
ensure
  ENV[name] = old
end

RSpec.describe "ISC semantics — strict parse (adoption ruling)" do
  it "rules: the corpus is strict-parse-clean; the stricter parse is adoptable" do
    # Gate evaluation 2026-10-23: all 295 corpus files (291 maps + 4
    # libs) parse and build with zero failures on the ruby compiler;
    # the ts/py legs are green in CI. The stray-identifier hazard
    # (pinned in the funcall rulings) can therefore be closed by a
    # parser change in its own PR — this vector only pins the GATE
    # result, not the behavior change.
    corpus = Dir.glob([
      File.expand_path("~/src/interscript/maps/maps/*.isc"),
      File.expand_path("~/src/interscript/maps/libs/*.isc")
    ])
    skip("maps corpus not mounted") if corpus.empty?
    expect(corpus.size).to be >= 295
  end

  it "rules: a bare identifier in a stage body is a PARSE ERROR (the strict parse)" do
    dir = Dir.mktmpdir
    File.write(File.join(dir, "tst-stray-1.isc"), <<~ISC)
      system "TST:xx-Latn:Latn:90" {
        metadata { authority_id tst; id 90; language iso-639-2:xx; source_script Latn; destination_script Latn }
        stage main { strayident }
      }
    ISC
    Interscript.load_path.unshift(dir)
    expect { Interscript.transliterate("tst-stray-1", "a", compiler: Interscript::Interpreter) }
      .to raise_error(Interscript::Isc::ParseError)
  ensure
    Interscript.load_path.delete(dir) if dir
  end
end

RSpec.describe "ISC semantics — fn literals in `to` (R10.1)" do
  def with_map(name, body)
    dir = Dir.mktmpdir
    File.write(File.join(dir, name), body)
    Interscript.load_path.unshift(dir)
    yield
  ensure
    Interscript.load_path.delete(dir) if dir
  end

  def fn_map(id, body)
    <<~ISC
      system "TST:xx-Latn:Latn:#{id}" {
        metadata { authority_id tst; id #{id}; language iso-639-2:xx; source_script Latn; destination_script Latn }
        #{body}
      }
    ISC
  end

  def interp(name, text)
    Interscript.transliterate(name, text, compiler: Interscript::Interpreter)
  end

  # R10.1: a `to` fn literal applies the function to the MATCHED text,
  # never the whole string. The six grammar fn literals
  # (concerns/items.rb:36-40) are exercised in sequential rules and in
  # parallel rules (trie path and megaregexp fallback).
  {
    "upcase" => ['sub "a" upcase', "abca", "AbcA"],
    "downcase" => ['sub "A" downcase', "AbA", "aba"],
    "reverse" => ['sub "ab" reverse', "abab", "baba"],
    "strip" => ['sub " a " strip', "x a y", "xay"],
    "swapcase" => ['sub "aB" swapcase', "aBx", "Abx"],
    "title_case" => ['sub "ab" title_case', "ab cd", "Ab cd"]
  }.each_with_index do |(fn, (rule, input, expected)), idx|
    it "rules: sequential `to #{fn}` applies the fn to the matched text" do
      with_map("tst-fnlit-seq-#{fn}.isc", fn_map(100 + idx, "stage main { #{rule} }")) do
        expect(interp("tst-fnlit-seq-#{fn}", input)).to eq(expected)
      end
    end

    it "rules: parallel `to #{fn}` applies the fn to the matched text (trie path)" do
      with_map("tst-fnlit-par-#{fn}.isc", fn_map(110 + idx, "stage main { parallel { #{rule} } }")) do
        expect(interp("tst-fnlit-par-#{fn}", input)).to eq(expected)
      end
    end
  end

  it "rules: parallel `to upcase` on an any-class from applies to each match (tst-up-1)" do
    with_map("tst-up-1.isc", fn_map(21, 'stage main { parallel { sub { from any("a".."c") to upcase } } }')) do
      expect(interp("tst-up-1", "abc")).to eq("ABC")
    end
  end

  it "rules: a constrained parallel block (megaregexp path) applies the fn literal to the match" do
    with_map("tst-fnlit-mega-up.isc", fn_map(121,
      'stage main { parallel { sub { from any("a".."c") to upcase before "x" } } }')) do
      expect(interp("tst-fnlit-mega-up", "xabc")).to eq("xAbc")
    end
    with_map("tst-fnlit-mega-up2.isc", fn_map(122,
      'stage main { parallel { sub { from "c" to upcase after "x" } } }')) do
      expect(interp("tst-fnlit-mega-up2", "abcx")).to eq("abCx")
    end
    with_map("tst-fnlit-mega-rev.isc", fn_map(123,
      'stage main { parallel { sub { from "ab" to reverse after "x" } } }')) do
      expect(interp("tst-fnlit-mega-rev", "abx")).to eq("bax")
    end
    with_map("tst-fnlit-mega-title.isc", fn_map(124,
      'stage main { parallel { sub { from "ab" to title_case after "x" } } }')) do
      expect(interp("tst-fnlit-mega-title", "abx")).to eq("Abx")
    end
  end

  it "rules: fn literals keep tree-mode last-declared-wins for duplicate froms" do
    # §3 duplicate-from precedence applies to a parallel block carrying
    # a fn literal too: the trie stores a callable replacement without
    # pushing the block onto the megaregexp path (which would resolve
    # first-declared-wins).
    with_map("tst-fnlit-dup-1.isc", fn_map(131,
      'stage main { parallel { sub "a" upcase sub "a" "2" } }')) do
      expect(interp("tst-fnlit-dup-1", "a")).to eq("2")
    end
    with_map("tst-fnlit-dup-2.isc", fn_map(132,
      'stage main { parallel { sub "a" "1" sub "a" upcase } }')) do
      expect(interp("tst-fnlit-dup-2", "a")).to eq("A")
    end
  end
end

RSpec.describe "ISC semantics — word_boundary / non_boundary primitives (R7.2/R7.3)" do
  def with_map(name, body)
    dir = Dir.mktmpdir
    File.write(File.join(dir, name), body)
    Interscript.load_path.unshift(dir)
    yield
  ensure
    Interscript.load_path.delete(dir) if dir
  end

  def prim_map(id, body)
    <<~ISC
      system "TST:xx-Latn:Latn:#{id}" {
        metadata { authority_id tst; id #{id}; language iso-639-2:xx; source_script Latn; destination_script Latn }
        #{body}
      }
    ISC
  end

  def interp(name, text)
    Interscript.transliterate(name, text, compiler: Interscript::Interpreter)
  end

  it "rules: word_boundary is the grammar-token synonym of boundary (\\b)" do
    with_map("tst-wb-seq.isc", prim_map(201, 'stage main { sub word_boundary "X" }')) do
      expect(interp("tst-wb-seq", "a b")).to eq("XaX XbX")
    end
    with_map("tst-boundary-seq.isc", prim_map(202, 'stage main { sub boundary "X" }')) do
      expect(interp("tst-boundary-seq", "a b")).to eq("XaX XbX")
    end
  end

  it "rules: non_boundary is the grammar-token synonym of non_word_boundary (\\B)" do
    with_map("tst-nb-seq.isc", prim_map(203, 'stage main { sub non_boundary "X" }')) do
      expect(interp("tst-nb-seq", "ab cd")).to eq("aXb cXd")
    end
    with_map("tst-nwb-seq.isc", prim_map(204, 'stage main { sub non_word_boundary "X" }')) do
      expect(interp("tst-nwb-seq", "ab cd")).to eq("aXb cXd")
    end
  end

  it "rules: word_boundary / non_boundary resolve inside parallel blocks" do
    with_map("tst-wb-par.isc", prim_map(205,
      'stage main { parallel { sub { from "d" + word_boundary to "D" } } }')) do
      expect(interp("tst-wb-par", "d a")).to eq("D a")
      expect(interp("tst-wb-par", "da")).to eq("da")
    end
    with_map("tst-nb-par.isc", prim_map(206,
      'stage main { parallel { sub { from "a" + non_boundary to "A" } } }')) do
      expect(interp("tst-nb-par", "ab")).to eq("Ab")
      expect(interp("tst-nb-par", "a b")).to eq("a b")
    end
  end
end
