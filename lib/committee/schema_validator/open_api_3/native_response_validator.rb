# frozen_string_literal: true

module Committee
  module SchemaValidator
    class OpenAPI3
      # Checks a response body as JSON text with the jsonschema_rs gem, without parsing it into Ruby objects.
      #
      # It only answers whether openapi_parser is sure to accept the body. Otherwise the body goes through
      # openapi_parser, which decides and builds the error. The conversion to JSON Schema may therefore be
      # stricter than openapi_parser, but never looser.
      class NativeResponseValidator
        class UnsupportedSchema < StandardError; end
        private_constant :UnsupportedSchema

        # Keywords that do not change validation.
        ANNOTATIONS = %w[title description default example examples deprecated readOnly writeOnly xml externalDocs].freeze
        # Keywords with the same meaning in OpenAPI 3.0 and JSON Schema Draft 4.
        # `not` and `oneOf` are left out: a stricter subschema would make them looser.
        KEYWORDS = %w[enum minLength maxLength minimum maximum exclusiveMinimum exclusiveMaximum minItems maxItems uniqueItems minProperties maxProperties required].freeze
        TYPES = %w[object array string integer number boolean].freeze
        COMPONENT_REFERENCE = %r{\A#/components/schemas/([A-Za-z0-9._-]+)\z}.freeze

        # Most RFC 3339 times. DateTime.rfc3339 accepts all of them but is slower.
        COMMON_DATE_TIME = /\A\d{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|1\d|2[0-8])T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-](?:0\d|1[0-4]):[0-5]\d)\z/.freeze

        class << self
          def date?(value)
            value.match?(/^\d{4}-\d{2}-\d{2}$/) && Date.iso8601(value) && true
          rescue ArgumentError
            false
          end

          def date_time?(value)
            COMMON_DATE_TIME.match?(value) || (DateTime.rfc3339(value) && true)
          rescue ArgumentError
            false
          end

          def email?(value)
            value.match?(URI::MailTo::EMAIL_REGEXP)
          end

          def uuid?(value)
            value.match?(/^\h{8}-\h{4}-\h{4}-\h{4}-\h{12}$/)
          end
        end

        # The formats openapi_parser checks, with the same checks.
        FORMATS = { 'date' => method(:date?).to_proc, 'date-time' => method(:date_time?).to_proc, 'email' => method(:email?).to_proc, 'uuid' => method(:uuid?).to_proc }.freeze

        def initialize
          require 'jsonschema_rs'
          @validators = {}.compare_by_identity
          @mutex = Mutex.new
        rescue LoadError
          raise LoadError, 'The option `native_response_validation` needs the jsonschema_rs gem. Add `gem "jsonschema_rs"` to your Gemfile.'
        end

        # @param [OpenAPIParser::Schemas::MediaType] media_type
        # @param [String] body
        # @return [Boolean] false when openapi_parser has to check the body
        def valid?(media_type, body)
          validator = @mutex.synchronize { @validators.fetch(media_type) { @validators[media_type] = build(media_type.schema) } }
          validator ? validator.valid?(body) : false
        rescue ArgumentError
          # The body is not a JSON document.
          false
        end

        private

        # @return [JSONSchema::JsonTextValidator, nil] nil when the schema cannot be converted
        def build(schema)
          return nil if schema.nil? || schema.root.use_3_1_features?

          components = schema.root.raw_schema.dig('components', 'schemas') || {}
          definitions = {}
          document = convert(schema.raw_schema, components, definitions)
          JSONSchema::JsonTextValidator.new({ 'allOf' => [document], 'definitions' => definitions }, draft: :draft4, validate_formats: true, formats: FORMATS)
        rescue UnsupportedSchema, JSONSchema::ValidationError, JSONSchema::ReferencingError, ArgumentError
          nil
        end

        def convert(schema, components, definitions)
          raise UnsupportedSchema unless schema.is_a?(Hash)
          # OpenAPI 3.0 ignores the keywords next to `$ref`.
          return convert_reference(schema['$ref'], components, definitions) if schema['$ref']

          converted = schema.each_with_object({}) do |(keyword, value), result|
            case keyword
            when *ANNOTATIONS, 'nullable', /\Ax-/
              next
            when *KEYWORDS
              result[keyword] = value
            when 'type'
              raise UnsupportedSchema unless TYPES.include?(value)

              result[keyword] = value
            when 'format'
              result[keyword] = value if FORMATS.key?(value)
            when 'items'
              result[keyword] = convert(value, components, definitions)
            when 'additionalProperties'
              result[keyword] = [true, false].include?(value) ? value : convert(value, components, definitions)
            when 'properties'
              result[keyword] = value.transform_values { |property| convert(property, components, definitions) }
            when 'allOf', 'anyOf'
              result[keyword] = value.map { |member| convert(member, components, definitions) }
            else
              raise UnsupportedSchema
            end
          end
          # `nullable` only applies to the `type` next to it.
          schema['nullable'] == true && converted['type'] && !converted['allOf'] && !converted['anyOf'] ? { 'anyOf' => [converted, { 'type' => 'null' }] } : converted
        end

        def convert_reference(reference, components, definitions)
          name = reference[COMPONENT_REFERENCE, 1]
          raise UnsupportedSchema unless components.key?(name)

          unless definitions.key?(name)
            # A schema can contain itself.
            definitions[name] = nil
            definitions[name] = convert(components[name], components, definitions)
          end
          { '$ref' => "#/definitions/#{name}" }
        end
      end
    end
  end
end
