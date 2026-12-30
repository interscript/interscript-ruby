require "date"

class Interscript::DSL::Metadata
  attr_accessor :node

  def initialize(yaml: false, map_name: "", library: true, &block)
    raise Interscript::MapLogicError, "Can't evaluate metadata from Ruby context" unless yaml
    @map_name = map_name
    @node = Interscript::Node::MetaData.new
    instance_exec(&block)
    @node[:nonstandard] = {}

    unless library
      NECESSARY_KEYS.each do |i|
        unless @node.data.key? i
          warn "[#{@map_name}] Necessary key #{i} wasn't defined. Defaulting to an empty string"
          @node[i] = ""
        end
      end
    end
  end

  STANDARD_STRING_KEYS = %i[authority_id id
    language source_script destination_script
    name creation_date adoption_date description
    character source confirmation_date original_description].freeze

  STANDARD_ARRAY_KEYS = %i[notes implementation_notes original_notes url].freeze

  NONSTANDARD_KEYS = %i[special_rules].freeze

  NECESSARY_KEYS = %i[name language source_script destination_script].freeze

  STANDARD_STRING_KEYS.each do |sym|
    define_method sym do |stuff|
      case stuff
      when String, Integer, Date
        @node[sym] = stuff.to_s
      when NilClass
        nil # accepted silently
      else
        warn "[#{@map_name}] Metadata key #{sym} expects a String, but #{stuff.class} was given"
        @node[sym] = stuff.inspect
      end
    end
  end

  STANDARD_ARRAY_KEYS.each do |sym|
    define_method sym do |stuff|
      @node[sym] = Array(stuff).map do |i|
        case i
        when String
          i
        else
          warn "[#{@map_name}] Metadata key #{sym} expects all Array elements to be String"
          i.inspect
        end
      end
    end
  end

  NONSTANDARD_KEYS.each do |sym|
    define_method sym do |stuff|
      warn "[#{@map_name}] Metadata key #{sym} is non-standard"
      (@node[:nonstandard] ||= {})[sym] = stuff
    end
  end
end
