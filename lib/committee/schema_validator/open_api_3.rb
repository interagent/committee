# frozen_string_literal: true

module Committee
  module SchemaValidator
    class OpenAPI3
      # @param [Committee::SchemaValidator::Option] validator_option
      def initialize(router, request, validator_option)
        @router = router
        @request = request
        @operation_object = router.operation_object(request)
        @validator_option = validator_option
      end

      def request_validate(request)
        return unless link_exist?

        request_unpack(request)
        request_schema_validation(request)

        copy_coerced_data_to_params(request)
      end

      def response_validate(status, headers, response, test_method = false, custom_body_parser = nil)
        full_body = if response.is_a?(String)
                      response
                    else
                      response.each_with_object(String.new(encoding: Encoding::BINARY)) { |chunk, body| body << chunk.b }.force_encoding(Encoding::UTF_8)
                    end

        content_type_key = headers.keys.detect { |k| k.casecmp?('Content-Type') }
        content_type = headers.fetch(content_type_key, nil)
        return if custom_body_parser.nil? && valid_native_response?(status, headers, content_type, full_body)

        parse_to_json = if validator_option.parse_response_by_content_type
                          Committee::SchemaValidator.json_media_type?(content_type)
                        else
                          true
                        end

        data = if custom_body_parser
                 custom_body_parser.call(full_body)
               elsif use_3_2_features? && Committee::SchemaValidator.sequential_json_media_type?(content_type)
                 Committee::SchemaValidator.parse_sequential_json(full_body, content_type)
               elsif parse_to_json
                 # HEAD responses have no body, but still require header validation.
                 full_body.empty? && @request.head? ? {} : JSON.parse(full_body)
               else
                 full_body
               end

        # TODO: refactoring name
        strict = test_method
        Committee::SchemaValidator::OpenAPI3::ResponseValidator.new(@operation_object, validator_option).call(status, headers, data, strict)
      end

      def link_exist?
        !@operation_object.nil?
      end

      # Expose the operation matched for the request, or nil if none matched
      # @return [Committee::SchemaValidator::OpenAPI3::OperationWrapper, nil]
      attr_reader :operation_object

      private

      attr_reader :validator_option

      def valid_native_response?(status, headers, content_type, body)
        native_validator = @router.native_response_validator
        return false if native_validator.nil? || validator_option.coerce_response_values
        return false unless Committee::SchemaValidator.json_media_type?(content_type)

        media_type = @operation_object.response_media_type(status, headers, content_type, validator_option.check_header)
        media_type ? native_validator.valid?(media_type, body) : false
      end

      def use_3_2_features?
        @operation_object.request_operation.operation_object.root.use_3_2_features?
      end

      def coerce_path_params(deserializer)
        path_params = deserializer&.deserialize_path_params(@operation_object.path_params)
        Committee::RequestUnpacker.indifferent_params(@operation_object.coerce_path_parameter(@validator_option, path_params))
      end

      def request_schema_validation(request)
        return unless @operation_object

        validator = Committee::SchemaValidator::OpenAPI3::RequestValidator.new(@operation_object, validator_option: validator_option)
        validator.call(request, path_params(request), query_params(request), body_params(request), header(request))
      end

      def path_params(request)
        request.env[validator_option.path_hash_key]
      end

      def query_params(request)
        request.env[validator_option.query_hash_key]
      end

      def body_params(request)
        request.env[validator_option.request_body_hash_key]
      end

      def header(request)
        request.env[validator_option.headers_key]
      end

      def request_unpack(request)
        media_type = @operation_object.request_operation.operation_object.request_body&.select_media_type(request.media_type)
        allow_json_array = media_type&.schema&.type == 'array'
        unpacker = Committee::RequestUnpacker.new(allow_empty_date_and_datetime: validator_option.allow_empty_date_and_datetime, allow_form_params: validator_option.allow_form_params, allow_get_body: validator_option.allow_get_body, allow_raw_body: true, allow_json_array: allow_json_array, allow_sequential_json: use_3_2_features?, allow_query_params: validator_option.allow_query_params, allow_non_get_query_params: validator_option.allow_non_get_query_params, optimistic_json: validator_option.optimistic_json,)

        request.env[validator_option.headers_key] = unpacker.unpack_headers(request)

        request_param, _is_form_params = unpacker.unpack_request_params(request)
        request.env[validator_option.request_body_hash_key] = request_param
        deserializer = ParameterDeserializer.new(@operation_object.request_operation) if validator_option.deserialize_parameters
        request.env[validator_option.path_hash_key] = coerce_path_params(deserializer)

        query_param = unpacker.unpack_query_params(request)
        query_param.merge!(request_param) if request.get? && validator_option.allow_get_body && request_param.is_a?(Hash)

        if validator_option.strict_query_params && validator_option.allow_query_params
          actual_query_params = Committee::RequestUnpacker.indifferent_params(request.GET)
          if deserializer
            actual_query_params = deserializer.normalize_query_params(actual_query_params)
            merged_query_params = deserializer.normalize_query_params(query_param)
            # Preserve body overrides for declared parameters without hiding unknown query keys.
            @operation_object.query_parameter_names.each do |name|
              actual_query_params[name] = merged_query_params[name] if actual_query_params.key?(name)
            end
            actual_query_params = deserializer.deserialize_query_params(actual_query_params)
          end
        end

        if deserializer
          query_values = validator_option.allow_query_params ? Rack::Utils.parse_query(request.query_string, '&') : {}
          # Do not restore query values that were overridden by the request body.
          query_values.reject! { |name, _| request.POST.key?(name) } if validator_option.allow_non_get_query_params
          query_values.reject! { |name, _| request_param.key?(name) } if request.get? && validator_option.allow_get_body && request_param.is_a?(Hash)
          query_param = deserializer.deserialize_query_params(query_param, query_values)

          headers = request.env[validator_option.headers_key]
          headers = deserializer.deserialize_headers(headers)
          request.env[validator_option.headers_key] = headers
        end

        request.env[validator_option.query_hash_key] = query_param
        @operation_object.validate_no_unknown_query_params(actual_query_params) if actual_query_params
      end

      def copy_coerced_data_to_params(request)
        order = if validator_option.parameter_overwrite_by_rails_rule
          # (high priority) path_hash_key -> query_param -> request_body_hash
                  [validator_option.request_body_hash_key, validator_option.query_hash_key, validator_option.path_hash_key]
        else
          # (high priority) path_hash_key -> request_body_hash -> query_param
          [validator_option.query_hash_key, validator_option.request_body_hash_key, validator_option.path_hash_key]
        end

        request.env[validator_option.params_key] = Committee::Utils.indifferent_hash
        order.each do |key|
          value = request.env[key]
          request.env[validator_option.params_key].merge!(Committee::Utils.deep_copy(value)) if value.is_a?(Hash)
        end
      end
    end
  end
end

require_relative "open_api_3/router"
require_relative "open_api_3/operation_wrapper"
require_relative "open_api_3/parameter_deserializer"
require_relative "open_api_3/request_validator"
require_relative "open_api_3/response_validator"
require_relative "open_api_3/native_response_validator"
