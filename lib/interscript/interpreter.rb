class Interscript::Interpreter < Interscript::Compiler
  # ISC-WF-1 W3 `language:` selection (Interscript.transliterate).
  include Interscript::LanguageAware

  # IS-1 v2 R10.1: the grammar's inline `to` fn literals. Each applies
  # the named Stdlib::Functions method to the MATCHED text — sequential
  # and parallel alike. `Items::Function` lowers to a Symbol; anything
  # else in `to` is a replacement item.
  FUNCTION_LITERALS = Interscript::Node::Rule::Sub::FUNCTION_LITERALS

  attr_accessor :map
  def compile(map, _: nil)
    @map = map
    self
  end

  def call(str, stage = :main, each: false, language: nil, &block)
    stage_name = stage
    stage = @map.stages[stage]
    # WO18 G4 (parity audit): a missing stage used to crash with an
    # accidental NoMethodError (nil flowed into execute_rule). rs's
    # named error is canon.
    raise Interscript::MapLogicError, %(stage "#{stage_name}" not found in #{@map.name}) unless stage
    if each
      e = Enumerator.new do |yielder|
        options = []
        options_set = false
        choices = nil

        i = 0

        loop do
          result = nil

          f = Fiber.new do
            # standard:disable Style/GlobalVars (deliberate $DEBUG / -d-flag debug idiom)
            $select_nth_string = true
            # standard:enable Style/GlobalVars
            result = Stage.new(@map, str, language: language,
              run_chain: ["map.#{@map.name}.stage.#{stage_name}"]).execute_rule(stage)
            # standard:disable Style/GlobalVars (deliberate $DEBUG / -d-flag debug idiom)
            $select_nth_string = false
            # standard:enable Style/GlobalVars
            Fiber.yield(:end)
          end

          iter = 0

          loop do
            break if f.resume == :end
            # hash is unused for now... some problems may arise in certain
            # scenarios that are not a danger right now, but i'm genuinely
            # unsure how it can be handled.
            #
            # This scenario is described in a commented out test.
            _, value, _ = f.resume
            if options_set
              f.resume(choices[i][iter])
            else
              options[iter] = value
              f.resume(0)
            end
            iter += 1
          end

          unless options_set
            options_set = true

            opts = options.map { |i| (0...i).to_a }
            # No rule offered an alternative: the one result is the whole
            # enumeration.
            choices = opts.empty? ? [[]] : opts[0].product(*opts[1..])
          end

          yielder.yield(result)

          i += 1
          break if i == choices.length
        end
      end

      if block_given?
        e.each(&block)
      else
        e
      end
    else
      Stage.new(@map, str, language: language,
        run_chain: ["map.#{@map.name}.stage.#{stage_name}"]).execute_rule(stage)
    end
  end

  # ISC-WF-1 W3: effective language for a run. A selection outside the
  # map's `languages` declaration (or any selection on a map without a
  # declaration) means every `when` guard is inert (spec §5.1).
  def self.select_language(map, language)
    return nil if language.nil?

    declared = map.languages
    return nil unless declared.is_a?(Interscript::Node::LanguagesDecl) &&
      declared.include?(language.to_sym)

    language.to_sym
  end

  # Does this replacement item carry a capture-ref template anywhere?
  # (WO18 G1: ref templates fail loud and named in a parallel pass.)
  def self.ref_template?(item)
    case item
    when Interscript::Node::Item::CaptureRef
      true
    when Interscript::Node::Item::Group
      item.children.any? { |c| ref_template?(c) }
    when Interscript::Node::Item::Repeat, Interscript::Node::Item::Maybe,
         Interscript::Node::Item::Some, Interscript::Node::Item::MaybeSome,
         Interscript::Node::Item::CaptureGroup
      ref_template?(item.data)
    else
      false
    end
  end

  # Does this rule pattern carry a `\N` backreference to a capture
  # group the pattern itself does not define? Machine-generated rule
  # patterns only: capture groups open with `(` not followed by `?`
  # (lookarounds and `(?:` are not capture groups); backrefs are `\N`.
  # Such a rule can never match (rs match_item fails a ref on an
  # unparticipated group), so a megaregexp pass drops it instead of
  # failing the combined compile (WO20 reverse-golden bgnpcgn-zho).
  def self.backref_without_group?(pattern)
    group_count = pattern.scan(/\((?!\?)/).size
    pattern.scan(/\\(\d+)/).any? { |(n)| n.to_i > group_count }
  end

  class Stage
    attr_reader :language

    def initialize(map, str, language: nil, run_chain: [])
      @str = str
      @map = map
      @language = Interscript::Interpreter.select_language(map, language)
      # maps#294: stages currently in flight, keyed "map.<doc>.stage.<name>"
      # (the resolved target, not the alias spelling). Seeded by
      # Interpreter#call with the invoked stage; every nested run extends it.
      @run_chain = run_chain
    end

    # R10.1: a `to` value is a fn literal when the grammar lowered a
    # function atom to its Symbol (`Items::Function` -> `:upcase`, ...).
    def function_literal? to
      to.is_a?(Symbol) && Interscript::Interpreter::FUNCTION_LITERALS.include?(to)
    end

    # ISC-WF-1 W3 guard applicability. Unguarded rules always apply; a
    # guarded rule applies only under a selected language that its `when`
    # list contains. Inert rules are absent from the pass (spec §5.1).
    def guard_applies? rule
      return true unless Interscript::Node::Rule::Sub === rule && rule.when_languages
      return false unless @language

      rule.when_languages.include?(@language)
    end

    # ISC-WF-1 W3: the effective rule set of a parallel pass = unguarded
    # rules ∪ guard-applicable rules; where an unguarded rule and a
    # guard-applicable rule share the same from-string, the
    # guard-applicable rule wins (spec §5.2). Passes without any guard
    # return the group untouched — zero change for pre-WF1 maps. Filtered
    # variants are memoized per selected language on the group so the
    # compiled-tree cache below stays per-language.
    def resolve_parallel_guards r
      return r unless r.children.any? { |c| Interscript::Node::Rule::Sub === c && c.when_languages }

      r.wf1_variants ||= {}
      r.wf1_variants[@language] ||= begin
        applicable = r.children.select { |c| guard_applies?(c) }
        guarded_froms = applicable
          .select { |c| Interscript::Node::Rule::Sub === c && c.when_languages }
          .map { |c| c.from.inspect }
        filtered = Interscript::Node::Group::Parallel.new
        filtered.children = applicable.reject do |c|
          Interscript::Node::Rule::Sub === c && !c.when_languages &&
            guarded_froms.include?(c.from.inspect)
        end
        filtered
      end
    end

    def execute_rule r
      return if r.reverse_run == true
      case r
      when Interscript::Node::Group::Parallel
        r = resolve_parallel_guards(r)
        # `each: true` re-runs the stage once per combination: the
        # compiled tree / megaregexp embeds the alternatives chosen when
        # it was built, so an enumerating run must rebuild it (and must
        # not cache a non-first selection) — otherwise the selection
        # never reaches the output.
        # standard:disable Style/GlobalVars (deliberate $DEBUG / -d-flag debug idiom)
        enumerating = $select_nth_string ? true : false
        # standard:enable Style/GlobalVars
        if r.cached_tree && !enumerating
          @str = Interscript::Stdlib.parallel_replace_tree(@str, r.cached_tree)
        elsif r.subs_regexp && r.subs_replacements && !enumerating
          # standard:disable Style/GlobalVars (deliberate $DEBUG / -d-flag debug idiom)
          @str = if $DEBUG_RE
            # standard:enable Style/GlobalVars
            Interscript::Stdlib.parallel_regexp_gsub_debug(@str, r.subs_regexp, r.subs_replacements)
          else
            Interscript::Stdlib.parallel_regexp_gsub(@str, r.subs_regexp, r.subs_replacements)
          end
        else
          begin
            # Try to build a tree
            subs_array = []
            r.children.each do |i|
              raise Interscript::SystemConversionError, "Can't parallelize #{i.class}" unless Interscript::Node::Rule::Sub === i
              raise Interscript::SystemConversionError, "Can't parallelize rules with :before" if i.before
              raise Interscript::SystemConversionError, "Can't parallelize rules with :after" if i.after
              raise Interscript::SystemConversionError, "Can't parallelize rules with :not_before" if i.not_before
              raise Interscript::SystemConversionError, "Can't parallelize rules with :not_after" if i.not_after
              next if i.reverse_run == true
              # R10.1 in the trie: a fn-literal `to` carries a callable
              # replacement (the matched key is passed to the function),
              # keeping tree-mode longest-match and last-declared-wins.
              to_value = if function_literal?(i.to)
                Interscript::Stdlib::FunctionLiteral.new(i.to)
              else
                build_item(i.to, :parstr)
              end
              subs_array << [build_item(i.from, :par), to_value]
            end
            tree = Interscript::Stdlib.parallel_replace_compile_tree(subs_array) # .sort_by{|k,v| -k.length})
            @str = Interscript::Stdlib.parallel_replace_tree(@str, tree)
            r.cached_tree = tree unless enumerating
            # $using_tree = true
          rescue
            # $using_tree = false
            # Otherwise let's build a megaregexp
            subs_array = []
            Interscript::Stdlib.deterministic_sort_by_max_length(r.children).each do |i|  # rule.from.max_length gives somewhat better test results, why is that
              raise Interscript::SystemConversionError, "Can't parallelize #{i.class}" unless Interscript::Node::Rule::Sub === i
              next if i.reverse_run == true
              pattern = build_regexp(i)
              # A from-pattern backreference to a group the pattern does
              # not itself define (reversed rules re-reference capture
              # groups their reversal hoisted away — the WO20
              # reverse-golden bgnpcgn-zho family) can never match: rs
              # `match_item` fails the ref on an unparticipated group,
              # and ruby's combined alternation refuses to compile the
              # numbered ref next to the named-group wrappers at all.
              # Drop the rule, mirroring the rs never-matches semantics.
              next if Interscript::Interpreter.backref_without_group?(pattern)
              # WO18 G1 canon: a ref TEMPLATE in a parallel pass fails
              # loud and named (spec/isc/semantics_spec.rb pins it).
              if Interscript::Interpreter.ref_template?(i.to)
                raise Interscript::SystemConversionError,
                  "Can't use CaptureRef in parallel mode"
              end
              # The megaregexp replacement carries the STRING build
              # (:str semantics — groups join, captures parenthesize,
              # refs become \N), which is what rs `build_replacement`
              # renders over the nth_string collapse. `build_item(:parstr)`
              # demotes to the :par product build and returns ARRAYS for
              # group `to`s — stringified as Ruby inspect into the
              # output (the WO20 reverse-golden odni-pus family).
              # rs also renders a sub's replacement LAZILY (only when
              # the rule fires): a re-only alias in a reversed `to` —
              # the boundary a word-boundary rule's reversal hoists onto
              # the to side — must not poison the whole pass when the
              # rule never matches (WO20 reverse-golden bgnpcgn-per /
              # un-prs family). Defer the build to match time in that
              # case.
              # R10.1: a fn-literal `to` applies the function to the
              # matched text (the gsub block passes the match).
              replacement = if function_literal?(i.to)
                Interscript::Stdlib::FunctionLiteral.new(i.to)
              else
                begin
                  build_item(i.to, :str)
                rescue Interscript::SystemConversionError
                  ->(_match) { build_item(i.to, :str) }
                end
              end
              subs_array << [pattern, replacement]
            end
            regexp = Interscript::Stdlib.parallel_regexp_compile(subs_array)
            replacements = subs_array.map(&:last)
            unless enumerating
              r.subs_regexp = regexp
              r.subs_replacements = replacements
            end
            # standard:disable Style/GlobalVars (deliberate $DEBUG / -d-flag debug idiom)
            if $DEBUG_RE
              # standard:enable Style/GlobalVars
              # puts subs_array.inspect
              # standard:disable Style/GlobalVars (deliberate $DEBUG / -d-flag debug idiom)
              $subs_array = subs_array
              # standard:enable Style/GlobalVars
              @str = Interscript::Stdlib.parallel_regexp_gsub_debug(@str, regexp, replacements)
            else
              @str = Interscript::Stdlib.parallel_regexp_gsub(@str, regexp, replacements)
            end
          end
        end
      when Interscript::Node::Group
        r.children.each do |t|
          # ISC-WF-1 W3: in sequence, an inert guarded rule is skipped.
          next unless guard_applies?(t)
          execute_rule(t)
        end
      when Interscript::Node::Rule::Sub
        return @str unless guard_applies?(r)
        @str = if function_literal?(r.to)
          fn = r.to
          @str.gsub(Regexp.new(build_regexp(r))) { |match| Interscript::Stdlib::Functions.public_send(fn, match) }
        else
          @str.gsub(Regexp.new(build_regexp(r)), build_item(r.to, :str))
        end
      when Interscript::Node::Rule::Funcall
        @str = Interscript::Stdlib::Functions.public_send(r.name, @str, **r.kwargs)
      when Interscript::Node::Rule::Run
        # WO18 G4 (parity audit): a missing run-target stage used to
        # crash with `NoMethodError undefined method 'reverse_run' for
        # nil`; raise the named error instead (rs canon).
        if r.stage.map
          doc = @map.dep_aliases[r.stage.map].document
          stage = doc.imported_stages[r.stage.name]
          raise Interscript::MapLogicError, %(stage "#{r.stage.name}" not found in #{doc.name}) unless stage
          @str = Stage.new(doc, @str, language: @language,
            run_chain: enter_run(doc, r.stage.name)).execute_rule(stage)
        else
          stage = @map.imported_stages[r.stage.name]
          raise Interscript::MapLogicError, %(stage "#{r.stage.name}" not found in #{@map.name}) unless stage
          @str = Stage.new(@map, @str, language: @language,
            run_chain: enter_run(@map, r.stage.name)).execute_rule(stage)
        end
      end

      @str
    end

    # maps#294 (WO20 fuzz): a self- or mutual-recursive `run stage.<x>`
    # recursed until SystemStackError — a crash-class death embedders
    # cannot handle (rs aborted the process outright pre-0.3.3; ts
    # overflowed its stack the same way). The run chain is threaded
    # through nested stages; a revisited RESOLVED target (document +
    # stage, not the alias spelling — a dependency chain may reuse one
    # alias for different targets) is a named MapLogicError carrying the
    # chain, in the directive's own syntax. Mirrors rs's shipped 0.3.3
    # guard and the W1 `use cycle:` named errors; py's conversion-time
    # guard fires earlier still. A NON-cyclic re-run (a diamond: two
    # callers sharing one downstream run) stays legal — the chain holds
    # only the stages in flight.
    def enter_run(doc, stage_name)
      entry = "map.#{doc.name}.stage.#{stage_name}"
      if @run_chain.include?(entry)
        raise Interscript::MapLogicError, "run cycle: #{(@run_chain + [entry]).join(" -> ")}"
      end
      @run_chain + [entry]
    end

    def build_regexp(r)
      from = build_item(r.from, :re)
      before = build_item(r.before, :re) if r.before
      after = build_item(r.after, :re) if r.after
      not_before = build_item(r.not_before, :re) if r.not_before
      not_after = build_item(r.not_after, :re) if r.not_after

      re = ""
      re += "(?<=#{before})" if before
      re += "(?<!#{not_before})" if not_before
      re += from
      re += "(?!#{not_after})" if not_after
      re += "(?=#{after})" if after
      re
    end

    def build_item i, target = nil, doc = @map
      i = i.nth_string if %i[str parstr].include? target
      i = Interscript::Node::Item.try_convert(i)
      target = :par if target == :parstr

      case i
      when Interscript::Node::Item::Alias
        if i.map
          d = doc.dep_aliases[i.map].document
          a = d.imported_aliases[i.name]
          raise Interscript::SystemConversionError, "Alias #{i.name} of #{i.stage.map} not found" unless a
          build_item(a.data, target, d)
        elsif Interscript::Stdlib::ALIASES.include?(i.name)
          if target != :re && Interscript::Stdlib.re_only_alias?(i.name)
            raise Interscript::SystemConversionError, "Can't use #{i.name} in a #{target} context"
          end
          Interscript::Stdlib::ALIASES[i.name]
        else
          a = doc.imported_aliases[i.name]
          raise Interscript::SystemConversionError, "Alias #{i.name} not found" unless a
          build_item(a.data, target, doc)
        end
      when Interscript::Node::Item::String
        if [:str, :par].include? target
          i.data
        else # if target == :re
          Regexp.escape(i.data)
        end
      when Interscript::Node::Item::Group
        if target == :par
          i.children.map do |j|
            build_item(j, target, doc)
          end.reduce([""]) do |j, k|
            Array(j).product(Array(k)).map(&:join)
          end
        else
          i.children.map { |j| build_item(j, target, doc) }.join
        end
      when Interscript::Node::Item::CaptureGroup
        if target == :par
          raise Interscript::SystemConversionError, "Can't use a CaptureGroup in a #{target} context"
        end
        "(" + build_item(i.data, target, doc) + ")"
      when Interscript::Node::Item::Maybe,
           Interscript::Node::Item::MaybeSome,
           Interscript::Node::Item::Some

        resuffix = {Interscript::Node::Item::Maybe => "?",
                    Interscript::Node::Item::Some => "+",
                    Interscript::Node::Item::MaybeSome => "*"}[i.class]

        if target == :par
          raise Interscript::SystemConversionError, "Can't use a MaybeSome in a #{target} context"
        end
        # maps#292 (WO20 fuzz): the optionality suffix must bind to the
        # WHOLE built body, not to its last atom — an unwrapped body like
        # `(?:x|y|z)[1-3]` + `?` made only `[1-3]` optional and the rule
        # silently never matched. Only a single-character string body is
        # its own atomic unit and may skip the group.
        if Interscript::Node::Item::String === i.data && i.data.data.length == 1
          build_item(i.data, target, doc) + resuffix
        else
          "(?:" + build_item(i.data, target, doc) + ")" + resuffix
        end
      when Interscript::Node::Item::CaptureRef
        if target == :par
          raise Interscript::SystemConversionError, "Can't use CaptureRef in parallel mode"
        end
        "\\#{i.id}"
      when Interscript::Node::Item::Any
        if target == :str
          # We may never reach this point
          raise Interscript::SystemConversionError, "Can't use Any in a string context"
        elsif target == :par
          i.data.map(&:data)
        elsif target == :re
          case i.value
          when Array
            data = i.data.map { |j| build_item(j, target, doc) }
            "(?:" + data.join("|") + ")"
          when String
            "[#{Regexp.escape(i.value)}]"
          when Range
            "[#{Regexp.escape(i.value.first)}-#{Regexp.escape(i.value.last)}]"
          end
        end
      end
    end
  end
  # standard:disable Layout/TrailingEmptyLines (deliberate)
end
# standard:enable Layout/TrailingEmptyLines
