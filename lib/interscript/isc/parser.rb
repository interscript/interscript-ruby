# frozen_string_literal: true

require "parsanol"

module Interscript
  module Isc
    # Entry point for parsing ISC source files.
    #
    #   tree = Interscript::Isc::Parser.parse(source)
    #   # => { system: { system_code: "...", body: [...] } }
    #
    # The returned tree is a parslet-shaped hash — lists of hashes with
    # symbol keys. Convert to a domain object via Interscript::Isc::DocumentBuilder.
    class Parser < Parsanol::Parser
      include Grammar::Core

      root :isc_source

      # The compiled grammar, shipped alongside the .parg source; the
      # runtime parses through it when parsanol carries PARG (>= 1.3.61)
      # and falls back to the Ruby-DSL grammar otherwise. Trees are
      # byte-identical by the corpus gate in the parg_diff spec.
      # Frozen: a constant read from a non-main Ractor must be shareable.
      ARTIFACT_PATH = File.expand_path("grammar/isc.artifact.json", __dir__).freeze

      class ArtifactUnavailable < StandardError; end

      class << self
        def parse(source, filename: nil)
          parse_with_callbacks(source, filename: filename)
        end

        def parse_with_callbacks(source, filename: nil)
          # parsanol is not Ractor-safe (its native backend memoises in
          # module constants): refuse a non-main Ractor with a named error.
          unless Ractor.current.equal?(Ractor.main)
            raise Interscript::SystemConversionError,
              "the Ruby Interpreter's ISC parser (parsanol) cannot run in a non-main " \
              "Ractor; parse and transliterate in the main Ractor"
          end

          tree = begin
            parse_with_artifact(source)
          rescue ArtifactUnavailable
            parse_with_dsl(source)
          end
          Normalizer.normalize(tree)
        rescue Parsanol::ParseFailed => e
          raise ParseError.new(e.message, filename: filename, source: source, cause: e)
        end

        def parse_with_artifact(source)
          artifact.parse("isc", source)
        end

        def parse_with_dsl(source)
          new.parse(source)
        end

        # The loaded artifact is per-Ractor: a Ractor cannot read a class
        # ivar holding an unshareable object.
        def artifact
          Ractor.current[:interscript_isc_artifact] ||= begin
            require "parsanol/parg"
            Parsanol::PARG::Artifact.load(ARTIFACT_PATH)
          rescue LoadError, StandardError => e
            raise ArtifactUnavailable, "parg artifact unavailable: #{e.class}: #{e.message}"
          end
        end

        def reset_artifact
          Ractor.current[:interscript_isc_artifact] = nil
        end
      end
    end

    class ParseError < StandardError
      attr_reader :filename, :source

      # Parsanol's expected-set dumps can run to hundreds of characters
      # (WO18 G9); the message keeps the position and the first few
      # alternatives — rs/ts/py give compact line:col pointers.
      MAX_EXPECTED = 6

      # `filename` and `source` are optional: an engine that reports a
      # parse failure of a source it parsed itself (the wasm engine) has
      # the message and the name, not the Ruby-side parse context.
      def initialize(message, filename: nil, source: nil, cause: nil)
        @filename = filename
        @source = source
        @cause = cause
        loc = filename ? "#{filename}: " : ""
        super("#{loc}#{self.class.trim_expected(message)}")
      end

      def self.trim_expected(message)
        message.sub(/expected one of \[([^\]]*)\]/) do
          items = Regexp.last_match(1).split(", ")
          if items.length > MAX_EXPECTED
            "expected one of [#{items.first(MAX_EXPECTED).join(", ")} …(+#{items.length - MAX_EXPECTED} more)]"
          else
            Regexp.last_match(0)
          end
        end
      end
    end
  end
end
