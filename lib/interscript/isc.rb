# frozen_string_literal: true

require "parsanol"

module Interscript
  module Isc
    autoload :Parser, "interscript/isc/parser"
    autoload :Transform, "interscript/isc/transform"
    autoload :DocumentBuilder, "interscript/isc/document_builder"
    autoload :Grammar, "interscript/isc/grammar"
    autoload :Items, "interscript/isc/items"
    autoload :Codemod, "interscript/isc/codemod"
    autoload :NodeAdapter, "interscript/isc/node_adapter"
    autoload :Model, "interscript/isc/model"
    autoload :YamlBridge, "interscript/isc/yaml_bridge"
    autoload :Serializer, "interscript/isc/serializer"
    autoload :Normalizer, "interscript/isc/normalizer"
    autoload :Generator, "interscript/isc/generator"
    autoload :ParseError, "interscript/isc/parser"

    SCHEMA_VERSION = 1

    def self.parse(source, filename: nil)
      Parser.parse(source, filename: filename)
    end

    def self.load_file(path)
      parse(File.read(path, encoding: "UTF-8"), filename: path)
    end
  end
end
