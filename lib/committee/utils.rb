# frozen_string_literal: true

module Committee
  module Utils
    INDIFFERENT_ACCESS = proc { |hash, key| hash[key.to_s] if Symbol === key }
    private_constant :INDIFFERENT_ACCESS

    # Creates a Hash with indifferent access.
    #
    # (Copied from Sinatra)
    def self.indifferent_hash
      Hash.new(&INDIFFERENT_ACCESS)
    end

    # Copies nested hashes and arrays, enabling string or symbol key access to the hashes.
    def self.deep_copy(from)
      case from
      when Hash
        copy = from.transform_values { |value| deep_copy(value) }
        copy.default_proc = INDIFFERENT_ACCESS
        copy
      when Array
        from.map { |value| deep_copy(value) }
      else
        from
      end
    end

    # OpenAPI 3.1 allows `type: [x, "null"]`; returns the first non-null type.
    def self.schema_type(schema)
      type = schema&.type
      type.is_a?(Array) ? (type - ['null']).first : type
    end
  end
end
