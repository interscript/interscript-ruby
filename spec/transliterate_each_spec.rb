RSpec.describe "Interscript#transliterate_each" do
  before :example do
    # standard:disable Style/GlobalVars (deliberate $DEBUG / -d-flag debug idiom)
    $compiler = Interscript::Interpreter
    # standard:enable Style/GlobalVars
  end

  it "works" do
    s = stage {
      sub "X", any("abcd")
      sub "Y", any("defg")
      sub "Z", any("ghij")
    }

    expect(s.call("XYZ", each: true).take(5)).to eq(%w[adg adh adi adj aeg])
  end

  # it "supports a certain scenario" do
  #   s = stage {
  #    sub "X", any(["x", any("abc"), "d"])
  #   }
  #
  #   expect(s.("X", each: true).to_a).to eq(%w[x x x a b c d d d])
  # end

  it "yields the one result when no rule offers an alternative" do
    outs = []
    Interscript.transliterate_each("bgnpcgn-ukr-Cyrl-Latn-2019", "Антон") { |out| outs << out }
    expect(outs).to eq(["Anton"])
  end

  # A parallel group's compiled tree is reused by every run; an
  # enumerating run must rebuild it so the selected alternative reaches
  # the output.
  it "enumerates a parallel group's alternatives" do
    s = stage {
      parallel {
        sub "X", any(["a", "b"])
        sub "Y", any(["c", "d"])
      }
    }

    expect(s.call("XY", each: true).to_a).to eq(%w[ac ad bc bd])
    expect(s.call("XY")).to eq("ac")
  end

  # Every rule's replacement is built for the pass whether or not the
  # rule matched, so an unmatched rule's alternatives repeat the result.
  it "counts the alternatives of a rule that did not match" do
    s = stage {
      parallel {
        sub "X", any(["a", "b"])
        sub "Y", any(["c", "d"])
      }
    }

    expect(s.call("X", each: true).to_a).to eq(%w[a a b b])
  end

  it "enumerates the same way after a previous call compiled the group" do
    s = stage {
      parallel {
        sub "X", any(["a", "b"])
        sub "Y", any(["c", "d"])
      }
    }

    expect(s.call("XY")).to eq("ac")
    expect(s.call("X", each: true).to_a).to eq(%w[a a b b])
    expect(s.call("XY", each: true).to_a).to eq(%w[ac ad bc bd])
    expect(s.call("XY", each: true).to_a).to eq(%w[ac ad bc bd])
  end

  # `after:` rules cannot form a tree: the group runs as a megaregexp,
  # whose replacements are likewise rebuilt per combination.
  it "enumerates a parallel group that runs as a megaregexp" do
    s = stage {
      parallel {
        sub "X", any(["a", "b"]), after: "Y"
        sub "Y", "c"
      }
    }

    expect(s.call("XY", each: true).to_a).to eq(%w[ac bc])
    expect(s.call("XY")).to eq("ac")
  end
end
