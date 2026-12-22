# rubocop:disable Style/GlobalVars
# spec-support globals; deliberate process-level state
module Interscript::Utils
  module Helpers
    def document name = nil, &block
      $example_id ||= 0
      $example_id += 1
      name ||= "example-#{$example_id}"

      Interscript::DSL::Document.new(name, &block).node.tap do |i|
        $documents ||= {}
        $documents[name] = i
      end
    end

    def stage &block
      document {
        stage(&block)
      }
    end
  end
end

class Interscript::Node::Document
  def call(str, stage = :main, compiler = nil, **kwargs)
    compiler ||= (Ractor.current.equal?(Ractor.main) ? $compiler : nil) || Interscript::Interpreter
    compiler.call(self).call(str, stage, **kwargs)
  end
end

module Interscript::DSL
  class << self
    alias_method :original_parse, :parse
    def parse(map_name, **kwargs)
      # The example documents live in main-ractor globals; a non-main
      # Ractor cannot read a global, so it just parses for real.
      if Ractor.current.equal?(Ractor.main) && $documents && $documents[map_name]
        $documents[map_name]
      else
        original_parse(map_name, **kwargs)
      end
    end
  end
end
# rubocop:enable Style/GlobalVars
