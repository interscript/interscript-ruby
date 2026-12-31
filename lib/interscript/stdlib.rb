class Interscript::Stdlib
  # An inline `to` function literal (`to upcase`, IS-1 v2 R10.1)
  # carried through the parallel trie: the matched text is passed to the
  # named Stdlib::Functions method. Value-equal by name so the
  # compiled-tree cache key (`Array#hash`) is stable across rebuilds.
  class FunctionLiteral
    attr_reader :name

    def initialize(name)
      @name = name.to_sym
    end

    def call(match)
      Interscript::Stdlib::Functions.public_send(name, match)
    end

    def ==(other)
      other.is_a?(FunctionLiteral) && other.name == name
    end
    alias_method :eql?, :==

    def hash
      [self.class, name].hash
    end
  end

  ALIASES = {
    any_character: ".",
    none: "",
    space: " ",
    whitespace: "[\\b \\t\\0\\r\\n]",
    boundary: "\\b",
    # IS-1 v2 R7.2/R7.3: grammar-token synonyms of the Stdlib boundary
    # aliases (`word_boundary` == `boundary`, `non_boundary` ==
    # `non_word_boundary`).
    word_boundary: "\\b",
    non_boundary: "\\B",
    non_word_boundary: "\\B",
    word: "\\w",
    not_word: "\\W",
    alpha: "[a-zA-Z]",
    not_alpha: "[^a-zA-Z]",
    digit: "\\d",
    not_digit: "\\D",
    line_start: "^",
    line_end: "$",
    string_start: "\\A",
    string_end: "\\z"
  }

  def self.re_only_alias?(a)
    !%i[none space].include?(a)
  end

  def self.boundary_like_alias?(a)
    %i[line_start line_end string_start string_end boundary word_boundary non_boundary non_word_boundary].include?(a)
  end

  # The compiled-replacement tree cache is per-Ractor: a Ractor cannot read
  # a module ivar that holds an unshareable object, so each Ractor keeps
  # its own.
  def self.treecache
    Ractor.current[:interscript_stdlib_treecache] ||= {}
  end

  def self.parallel_regexp_compile(subs_hash)
    # puts subs_hash.inspect
    regexp = subs_hash.each_with_index.map do |p, i|
      "(?<_%d>%s)" % [i, p[0]]
    end.join("|")
    Regexp.compile(regexp)
    # puts subs_regexp.inspect
  end

  def self.parallel_regexp_gsub(string, subs_regexp, subs_hash)
    string.gsub(subs_regexp) do |match|
      lm = Regexp.last_match
      # Extract the match name
      idx = lm.named_captures.compact.keys.first[1..].to_i
      # A deferred replacement (a `to` whose parstr build raises
      # eagerly — rs renders replacements only when a rule fires)
      # builds now. A fn literal (R10.1) receives the matched text.
      replacement = subs_hash[idx]
      (replacement.is_a?(Proc) || replacement.is_a?(FunctionLiteral)) ? replacement.call(match) : replacement
    end
  end

  def self.parallel_regexp_gsub_debug(string, subs_regexp, subs_array)
    # only gathering debug info, test data is available in maps_analyze_staging
    # standard:disable Style/GlobalVars (deliberate $DEBUG / -d-flag debug idiom)
    $subs_matches = []
    # standard:enable Style/GlobalVars
    # standard:disable Style/GlobalVars (deliberate $DEBUG / -d-flag debug idiom)
    $subs_regexp = subs_regexp
    # standard:enable Style/GlobalVars
    # $subs_array = subs_array
    string.gsub(subs_regexp) do |match|
      lm = Regexp.last_match
      # puts lm.inspect
      # Extract the match name
      matched = lm.named_captures.compact.keys.first
      # puts matched.inspect
      # puts [lm.begin(matched), lm.end(matched)].inspect
      idx = matched[1..].to_i
      replacement = subs_array[idx]
      debug_info = {begin: lm.begin(matched), end: lm.end(matched), idx: idx, result: replacement}
      # standard:disable Style/GlobalVars (deliberate $DEBUG / -d-flag debug idiom)
      $subs_matches << debug_info
      # standard:enable Style/GlobalVars
      (replacement.is_a?(Proc) || replacement.is_a?(FunctionLiteral)) ? replacement.call(match) : replacement
    end
  end

  def self.parallel_replace_compile_hash(a)
    h = {}
    a.each do |from, to|
      h[from] = to
    end
    h
  end

  def self.parallel_replace_hash(str, h)
    newstr = ""
    len = str.length
    max_key_len = h.keys.map(&:length).max
    i = 0
    while i < len
      max_key_len.downto(1).each do |checked_len|
        substr = str[i, checked_len]
        if h[substr]
          newstr << h[substr]
          i += substr.length
        elsif checked_len == 1
          newstr << str[i, 1]
          i += 1
        end
      end
    end
    newstr
  end

  # hash can be either a hash or a hash-like array
  def self.parallel_replace_compile_tree(hash)
    hh = hash.hash
    if (tree = treecache[hh])
      tree
    else
      tree = {}
      hash.each do |from, to|
        from = Array(from)
        from.each do |f|
          branch = tree
          chars = f.chars
          chars[0..-2].each do |c|
            branch[c.ord] ||= {}
            branch = branch[c.ord]
          end
          branch[chars.last.ord] ||= {}
          branch[chars.last.ord][nil] = to
        end
      end
      treecache[hh] = tree
    end
  end

  def self.parallel_replace_tree(str, tree)
    newstr = ""
    len = str.length
    i = 0
    while i < len
      c = str[i]

      sub = ""
      branch = tree
      match, repl = nil, nil

      j = 0
      while j < len - i
        cc = str[i + j]
        if branch.include? cc.ord
          branch = branch[cc.ord]
          sub << cc
          if branch.include? nil
            match = sub.dup
            repl = branch[nil]
          end
          j += 1
        else
          break
        end
      end

      if match
        i += match.length
        newstr << (repl.is_a?(FunctionLiteral) ? repl.call(match) : repl)
      else
        newstr << c
        i += 1
      end
    end
    newstr
  end

  def self.parallel_replace(str, hash)
    tree = parallel_replace_compile_tree(hash)
    parallel_replace_tree(str, tree)
  end

  # On Windows at least, sort_by is non-deterministic. Let's add some determinism
  # to our efforts.
  def self.deterministic_sort_by_max_length(ary)
    # Deterministic on Linux:
    # ary.sort_by{ |rule| -rule.max_length }

    ary.each_with_index.sort_by { |rule, idx| -rule.max_length * 100000 + idx }.map(&:first)
  end

  def self.available_functions
    # WO18 G8 (parity audit): the ISC fn literals upcase/reverse/strip/
    # swapcase are part of the grammar surface; declare them alongside
    # the classic set (Stdlib::Functions implements all four).
    %i[title_case downcase upcase compose decompose separate unseparate reverse strip swapcase secryst rababa rababa_reverse]
  end

  def self.reverse_function
    {
      title_case: :downcase, # Those two are best-effort,
      downcase: :title_case, # but probably wrong.

      compose: :decompose,
      decompose: :compose,

      separate: :unseparate,
      unseparate: :separate,

      rababa: :rababa_reverse,
      rababa_reverse: :rababa
    }
  end

  autoload :Functions, "interscript/stdlib/functions"
end
