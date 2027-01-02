# frozen_string_literal: true

require "test_helper"

describe Committee::Middleware::RequestValidation do
  include Rack::Test::Methods

  def app
    @app
  end

  it "OpenAPI3 pass through a valid request" do
    @app = new_rack_app(schema: open_api_3_schema)
    params = { "string_post_1" => "cloudnasium" }
    header "Content-Type", "application/json"
    post "/characters", JSON.generate(params)

    assert_equal 200, last_response.status
  end

  describe "sequential JSON request bodies" do
    [
      ['application/jsonl', '', "\n"],
      ['application/x-ndjson', '', "\r\n"],
      ['application/json-seq', "\x1e", "\n\x1e"],
      ['application/geo+json-seq', "\x1e", "\n\x1e"],
    ].each do |content_type, prefix, separator|
      it "validates each #{content_type} record and the complete array" do
        encode = ->(records) { "#{prefix}#{records.join(separator)}\n" }
        first = prefix.empty? ? '{"a":1}' : JSON.pretty_generate('a' => 1)
        body = encode.call([first, '{"a":2}'])
        check_body = lambda { |env|
          assert_equal [{ 'a' => 1 }, { 'a' => 2 }], env['committee.request_body_hash']
          assert_equal body, env['rack.input'].read
          [200, {}, []]
        }
        @app = new_rack_app_with_lambda(check_body, schema: sequential_request_schema(content_type))
        header 'Content-Type', "#{content_type}; charset=utf-8"

        post '/numbers', body
        assert_equal 200, last_response.status, last_response.body

        post '/numbers', encode.call([first, '{}'])
        assert_equal 400, last_response.status
        assert_match(/required.*a/i, last_response.body)

        post '/numbers', encode.call([first, '{'])
        assert_equal 400, last_response.status
        assert_equal "Request body wasn't valid JSON.", JSON.parse(last_response.body)['message']

        post '/numbers', encode.call([first, '{"a":2}', '{"a":3}'])
        assert_equal 400, last_response.status
      end
    end

    it "treats an empty sequential JSON request as an empty array" do
      check_body = lambda { |env|
        assert_equal [], env['committee.request_body_hash']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_body, schema: sequential_request_schema('application/jsonl'))
      header 'Content-Type', 'application/jsonl'

      post '/numbers', ''

      assert_equal 200, last_response.status, last_response.body
    end

    it "keeps sequential JSON request bodies raw before OpenAPI 3.2" do
      body = "{\"a\":1}\n{\"a\":2}\n"
      check_body = lambda { |env|
        assert_equal body, env['committee.request_body_hash']
        assert_equal body, env['rack.input'].read
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_body, schema: sequential_request_schema('application/jsonl', version: '3.1.0', type: 'string'))
      header 'Content-Type', 'application/jsonl'

      post '/numbers', body

      assert_equal 200, last_response.status, last_response.body
    end

    it "respects allow_get_body for sequential JSON requests" do
      body = "{\"a\":1}\n"
      check_body = lambda { |env|
        assert_equal({}, env['committee.request_body_hash'])
        assert_equal body, env['rack.input'].read
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_body, schema: sequential_request_schema('application/jsonl', method: 'get'))

      get '/numbers', {}, { input: body, 'CONTENT_TYPE' => 'application/jsonl' }

      assert_equal 200, last_response.status, last_response.body
    end
  end

  describe "DELETE request bodies" do
    %w[3.1.0 3.2.0].each do |version|
      describe "OpenAPI #{version}" do
        it "validates the body and preserves it and query parameters for the application" do
          body = JSON.generate("reason" => "cleanup")
          check_body = lambda { |env|
            assert_equal({ "reason" => "cleanup" }, env['committee.request_body_hash'])
            assert_equal({ "limit" => 2 }, env['committee.query_hash'])
            assert_equal body, env['rack.input'].read
            [200, {}, []]
          }
          @app = new_rack_app_with_lambda(check_body, schema: delete_body_schema(version))

          header "Content-Type", "application/json"
          delete "/events?limit=2", body

          assert_equal 200, last_response.status, last_response.body
        end

        [
          ["a property of the wrong type", '{"reason":123}', "application/json"],
          ["a missing required property", '{}', "application/json"],
          ["an unsupported media type", '{"reason":"cleanup"}', "text/plain"],
          ["a missing required body", '', "application/json"],
        ].each do |description, body, content_type|
          it "rejects #{description}" do
            @app = new_rack_app(schema: delete_body_schema(version))

            header "Content-Type", content_type
            delete "/events?limit=2", body

            assert_equal 400, last_response.status, last_response.body
          end
        end

        it "accepts an empty optional body" do
          @app = new_rack_app(schema: delete_body_schema(version, required: false))

          header "Content-Type", "text/plain"
          delete "/events?limit=2", ""

          assert_equal 200, last_response.status, last_response.body
        end

        it "preserves query validation without a declared request body" do
          @app = new_rack_app(schema: delete_body_schema(version, declared: false))

          header "Content-Type", "text/plain"
          delete "/events?limit=2", "unchecked body"
          assert_equal 200, last_response.status, last_response.body

          delete "/events?limit=invalid", "unchecked body"
          assert_equal 400, last_response.status, last_response.body
        end
      end
    end

    it "ignores a declared body in OpenAPI 3.0" do
      @app = new_rack_app(schema: delete_body_schema('3.0.3'))

      ["application/json", "text/plain"].each do |content_type|
        header "Content-Type", content_type
        delete "/events?limit=2", JSON.generate("reason" => 123)

        assert_equal 200, last_response.status, last_response.body
      end
    end
  end

  describe "raw request bodies" do
    ['application/json-seq', 'application/json-seq; charset=utf-8'].each do |content_type|
      it "validates #{content_type} as a raw body and preserves it for the application" do
        body = "\x1e{\"x\":\"y\"}\n\x1e{\"a\":\"b\"}\n"
        document = open_api_3_data
        document['paths']['/characters']['post']['requestBody']['content'] = { 'application/json-seq' => { 'schema' => { 'type' => 'string' } } }
        schema = Committee::Drivers.load_from_data(document, open_api_3_schema_path, parser_options: { strict_reference_validation: true })
        check_body = lambda { |env|
          assert_equal body, env['committee.request_body_hash']
          assert_equal body, env['rack.input'].read
          [200, {}, []]
        }
        @app = new_rack_app_with_lambda(check_body, schema: schema)

        header 'Content-Type', content_type
        post '/characters', body

        assert_equal 200, last_response.status, last_response.body
      end
    end

    it "validates text and preserves the body for the application" do
      check_body = lambda { |env|
        assert_equal "hello", env['committee.request_body_hash']
        assert_equal({ "source" => "test" }, env['committee.params'])
        assert_equal "hello", env['rack.input'].read
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_body, schema: text_body_schema)

      header "Content-Type", "text/plain; charset=utf-8"
      post "/characters?source=test", "hello"

      assert_equal 200, last_response.status, last_response.body
    end

    it "rejects text that violates the string schema" do
      @app = new_rack_app(schema: text_body_schema)

      header "Content-Type", "text/plain"
      ["hi", ""].each do |body|
        post "/characters", body

        assert_equal 400, last_response.status
        assert_match(/shorter than min length/, last_response.body)
      end
    end

    it "accepts a binary string request body" do
      content = "\x00\xFF".b
      check_body = lambda { |env|
        assert_equal content, env['committee.request_body_hash']
        assert_equal content, env['rack.input'].read
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_body, schema: open_api_3_schema)

      header "Content-Type", "application/binary"
      post "/validate_content_types", content

      assert_equal 200, last_response.status, last_response.body
    end

    it "respects allow_get_body without merging text into query params" do
      [false, true].each do |allow_get_body|
        check_body = lambda { |env|
          assert_equal(allow_get_body ? "hello" : {}, env['committee.request_body_hash'])
          assert_equal({ "source" => "test" }, env['committee.params'])
          [200, {}, []]
        }
        @app = new_rack_app_with_lambda(check_body, schema: open_api_3_schema, allow_get_body: allow_get_body)

        get "/characters", { source: "test" }, { input: "hello", "CONTENT_TYPE" => "text/plain" }

        assert_equal 200, last_response.status
      end
    end
  end

  it "accepts an empty optional body through Rack::Lint" do
    app = Rack::Lint.new(new_rack_app(schema: open_api_3_schema))
    env = Rack::MockRequest.env_for("/characters", method: "POST", input: "", "CONTENT_TYPE" => "text/plain")

    status, _headers, body = app.call(env)

    assert_equal 200, status
    body.close if body.respond_to?(:close)
  end

  it "accepts a JSON array request body declared by OpenAPI3" do
    check_body = lambda { |env|
      assert_equal [1, 2], env['committee.request_body_hash']
      assert_equal({ 'source' => 'test' }, env['committee.params'])
      [200, {}, []]
    }
    @app = new_rack_app_with_lambda(check_body, schema: array_body_schema)

    header "Content-Type", "application/json"
    post "/numbers?source=test", '[1,2]'

    assert_equal 200, last_response.status
  end

  it "validates items in a JSON array request body" do
    @app = new_rack_app(schema: array_body_schema)

    header "Content-Type", "application/json"
    post "/numbers", '[1,"invalid"]'

    assert_equal 400, last_response.status
  end

  [
    ['application/json', '[1,2]', [1, 2], { 'type' => 'array', 'items' => { 'type' => 'integer' } }],
    ['text/plain', 'hello', 'hello', { 'type' => 'string' }],
  ].each do |content_type, body, expected_body, body_schema|
    it "preserves query parameters with an allowed GET #{content_type} body" do
      parameter = { 'name' => 'ids', 'in' => 'query', 'required' => true, 'schema' => { 'type' => 'array', 'items' => { 'type' => 'integer' } }, }
      document = query_param_document(parameter)
      document['paths']['/events']['get']['requestBody'] = { 'required' => true, 'content' => { content_type => { 'schema' => body_schema } } }
      schema = Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
      check_parameter = lambda { |env|
        assert_equal expected_body, env['committee.request_body_hash']
        assert_equal [3, 4], env['committee.query_hash']['ids']
        assert_equal({ 'ids' => [3, 4] }, env['committee.params'])
        assert_equal body, env['rack.input'].read
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: schema, allow_get_body: true)

      get '/events?ids=3&ids=4', {}, { input: body, 'CONTENT_TYPE' => content_type }

      assert_equal 200, last_response.status, last_response.body
    end
  end

  it "not parameter request" do
    check_parameter_string = lambda { |_|
      [200, { integer: 1 }, []]
    }

    @app = new_rack_app_with_lambda(check_parameter_string, schema: open_api_3_schema)

    put "/validate_no_parameter", { no_schema: 'no' }
  end

  it "passes given a datetime and with coerce_date_times enabled on GET endpoint" do
    params = { "datetime_string" => "2016-04-01T16:00:00.000+09:00" }

    check_parameter = lambda { |env|
      assert_equal DateTime, env['test.query_hash']["datetime_string"].class
      assert_equal String, env['rack.request.query_hash']["datetime_string"].class
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, schema: open_api_3_schema, coerce_date_times: true, query_hash_key: "test.query_hash")

    get "/string_params_coercer", params
    assert_equal 200, last_response.status
  end

  it "passes given a datetime and with coerce_date_times enabled on GET endpoint overwrite query_hash" do
    params = { "datetime_string" => "2016-04-01T16:00:00.000+09:00" }

    check_parameter = lambda { |env|
      assert_nil env['committee.query_hash']
      assert_equal DateTime, env['rack.request.query_hash']["datetime_string"].class
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, schema: open_api_3_schema, coerce_date_times: true, query_hash_key: "rack.request.query_hash")

    get "/string_params_coercer", params
    assert_equal 200, last_response.status
  end

  it "passes given a valid parameter on GET endpoint with request body and allow_get_body=true" do
    params = { "data" => "abc" }

    @app = new_rack_app(schema: open_api_3_schema, allow_get_body: true)

    get "/get_endpoint_with_required_parameter", { no_problem: true }, { input: params.to_json }
    assert_equal 200, last_response.status
  end

  it "errors given valid parameter on GET endpoint with request body and allow_get_body=false" do
    params = { "data" => "abc" }

    @app = new_rack_app(schema: open_api_3_schema, allow_get_body: false)

    get "/get_endpoint_with_required_parameter", { no_problem: true }, { input: params.to_json }
    assert_equal 400, last_response.status
  end

  it "passes given a datetime and with coerce_date_times enabled on GET endpoint with request body" do
    params = { "datetime_string" => "2016-04-01T16:00:00.000+09:00" }

    check_parameter = lambda { |env|
      assert_equal DateTime, env['committee.params']["datetime_string"].class
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, schema: open_api_3_schema, coerce_date_times: true, allow_get_body: true)

    get "/string_params_coercer", { no_problem: true }, { input: params.to_json }
    assert_equal 200, last_response.status
  end

  it "passes given a datetime and with coerce_date_times enabled on POST endpoint" do
    params = { "nested_array" => [{ "update_time" => "2016-04-01T16:00:00.000+09:00", "nested_coercer_object" => { "update_time" => "2016-04-01T16:00:00.000+09:00", }, "nested_no_coercer_object" => { "update_time" => "2016-04-01T16:00:00.000+09:00", }, "nested_coercer_array" => [{ "update_time" => "2016-04-01T16:00:00.000+09:00", }], "nested_no_coercer_array" => [{ "update_time" => "2016-04-01T16:00:00.000+09:00", }] }, { "update_time" => "2016-04-01T16:00:00.000+09:00", }] }

    check_parameter = lambda { |env|
      nested_array = env['committee.params']["nested_array"]
      first_data = nested_array[0]
      assert_kind_of DateTime, first_data["update_time"]

      second_data = nested_array[1]
      assert_kind_of DateTime, second_data["update_time"]

      assert_kind_of DateTime, first_data["nested_coercer_object"]["update_time"]

      assert_kind_of String, first_data["nested_no_coercer_object"]["update_time"]

      assert_kind_of DateTime, first_data["nested_coercer_array"].first["update_time"]
      assert_kind_of String, first_data["nested_no_coercer_array"].first["update_time"]
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, schema: open_api_3_schema, coerce_date_times: true, coerce_recursive: true)

    header "Content-Type", "application/json"
    post "/string_params_coercer", JSON.generate(params)

    assert_equal 200, last_response.status
  end

  it "errors given an invalid datetime string with coerce_date_times enabled" do
    @app = new_rack_app(schema: open_api_3_schema, coerce_date_times: true)
    params = { "datetime_string" => "invalid_datetime_format" }
    get "/string_params_coercer", params

    assert_equal 400, last_response.status
    assert_match(/invalid_datetime/i, last_response.body)
  end

  it "passes a nested object with recursive option" do
    params = { "nested_array" => [{ "update_time" => "2016-04-01T16:00:00.000+09:00", "per_page" => "1", }], }

    check_parameter = lambda { |env|
      hash = env["committee.query_hash"]
      assert_equal DateTime, hash['nested_array'].first['update_time'].class
      assert_equal 1, hash['nested_array'].first['per_page']

      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, coerce_query_params: true, coerce_recursive: true, coerce_date_times: true, schema: open_api_3_schema)

    get "/string_params_coercer", params

    assert_equal 200, last_response.status
  end

  it "passes given a nested datetime and with coerce_recursive=true and coerce_date_times=true on POST endpoint" do
    params = { "nested_array" => [{ "update_time" => "2016-04-01T16:00:00.000+09:00", "per_page" => 1, "nested_coercer_object" => { "update_time" => "2016-04-01T16:00:00.000+09:00", "threshold" => 1.5 }, "nested_no_coercer_object" => { "per_page" => 1, "threshold" => 1.5 }, "nested_coercer_array" => [{ "update_time" => "2016-04-01T16:00:00.000+09:00", "threshold" => 1.5 }], "nested_no_coercer_array" => [{ "per_page" => 1, "threshold" => 1.5 }], "integer_array" => [1, 2, 3], "datetime_array" => ["2016-04-01T16:00:00.000+09:00", "2016-04-01T17:00:00.000+09:00", "2016-04-01T18:00:00.000+09:00"] }, { "update_time" => "2016-04-01T16:00:00.000+09:00", "per_page" => 1, "threshold" => 1.5 }, { "threshold" => 1.5, "per_page" => 1 }] }

    check_parameter = lambda { |env|
      hash = env['committee.params']
      array = hash['nested_array']

      assert_equal DateTime, array.first['update_time'].class
      assert_equal 1, array.first['per_page']
      assert_equal DateTime, array.first['nested_coercer_object']['update_time'].class
      assert_equal 1, array.first['nested_no_coercer_object']['per_page']
      assert_equal 2, array.first['integer_array'][1]
      assert_equal DateTime, array.first['datetime_array'][0].class
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, coerce_date_times: true, schema: open_api_3_schema)

    header "Content-Type", "application/json"
    post "/string_params_coercer", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  it "errors given an empty datetime string with allow_empty_date_and_datetime disabled" do
    @app = new_rack_app(schema: open_api_3_schema)
    params = { "datetime_string" => "" }
    get "/string_params_coercer", params

    assert_equal 400, last_response.status
    assert_match(/\\"\\" is not conformant with date-time format/i, last_response.body)
  end

  it "passes given an empty datetime string with allow_empty_date_and_datetime enabled" do
    @app = new_rack_app(schema: open_api_3_schema, allow_empty_date_and_datetime: true)
    params = { "datetime_string" => "" }
    get "/string_params_coercer", params

    if OpenAPIParser::VERSION >= "2.2.5"
      assert_equal 200, last_response.status
    else
      assert_equal 400, last_response.status
      assert_match(/\\"\\" is not conformant with date-time format/i, last_response.body)
    end
  end

  it "errors given an empty date string with allow_empty_date_and_datetime disabled" do
    @app = new_rack_app(schema: open_api_3_schema)
    params = { "date_string" => "" }
    get "/string_params_coercer", params

    assert_equal 400, last_response.status
    assert_match(/\\"\\" is not conformant with date format/i, last_response.body)
  end

  it "passes given an empty date string with allow_empty_date_and_datetime enabled" do
    @app = new_rack_app(schema: open_api_3_schema, allow_empty_date_and_datetime: true)
    params = { "date_string" => "" }
    get "/string_params_coercer", params

    if OpenAPIParser::VERSION >= "2.2.5"
      assert_equal 200, last_response.status
    else
      assert_equal 400, last_response.status
      assert_match(/\\"\\" is not conformant with date format/i, last_response.body)
    end
  end

  it "OpenAPI3 detects an invalid request" do
    @app = new_rack_app(schema: open_api_3_schema, strict: true)
    header "Content-Type", "application/json"
    params = { "string_post_1" => 1 }
    post "/characters", JSON.generate(params)
    assert_equal 400, last_response.status
    assert_match(/expected string, but received Integer:/i, last_response.body)
  end

  it "rescues JSON errors" do
    @app = new_rack_app(schema: open_api_3_schema)
    header "Content-Type", "application/json"
    post "/characters", "{x:y}"
    assert_equal 400, last_response.status
    assert_match(/valid json/i, last_response.body)
  end

  it "take a prefix" do
    @app = new_rack_app(prefix: "/v1", schema: open_api_3_schema)
    params = { "string_post_1" => "cloudnasium" }
    header "Content-Type", "application/json"
    post "/v1/characters", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  it "take a prefix with invalid data" do
    @app = new_rack_app(prefix: "/v1", schema: open_api_3_schema)
    params = { "string_post_1" => 1 }
    header "Content-Type", "application/json"
    post "/v1/characters", JSON.generate(params)
    assert_equal 400, last_response.status
    assert_match(/expected string, but received Integer: /i, last_response.body)
  end

  it "ignores paths outside the prefix" do
    @app = new_rack_app(prefix: "/v1", schema: open_api_3_schema)
    params = { "string_post_1" => 1 }
    header "Content-Type", "application/json"
    post "/characters", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  it "ignores similar prefix paths outside the prefix in strict mode" do
    @app = new_rack_app(prefix: "/v1", schema: open_api_3_schema, strict: true)
    params = { "string_post_1" => 1 }
    header "Content-Type", "application/json"
    post "/v11/characters", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  it "don't check prefix with no option" do
    @app = new_rack_app(schema: open_api_3_schema)
    params = { "string_post_1" => 1 }
    header "Content-Type", "application/json"
    post "/v1/characters", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  it "OpenAPI3 pass not exist href" do
    @app = new_rack_app(schema: open_api_3_schema)
    get "/unknown"
    assert_equal 200, last_response.status
  end

  it "OpenAPI3 pass not exist href in strict mode" do
    @app = new_rack_app(schema: open_api_3_schema, strict: true)
    get "/unknown"
    assert_equal 404, last_response.status
  end

  it "OpenAPI3 parser not exist required key" do
    @app = new_rack_app(raise: true, schema: open_api_3_schema)

    e = assert_raises(Committee::InvalidRequest) do
      get "/validate", nil
    end

    assert_match(/missing required parameters: query_string/i, e.message)
  end

  it "raises error when required path parameter is invalid" do
    @app = new_rack_app(raise: true, schema: open_api_3_schema)

    e = assert_raises(Committee::InvalidRequest) do
      not_an_integer = 'abc'
      get "/coerce_path_params/#{not_an_integer}", nil
    end

    assert_match(/expected integer, but received String: \"abc\"/i, e.message)
  end

  it "optionally raises an error" do
    @app = new_rack_app(raise: true, schema: open_api_3_schema)
    header "Content-Type", "application/json"
    assert_raises(Committee::InvalidRequest) do
      post "/characters", "{x:y}"
    end
  end

  it "optionally coerces query params" do
    @app = new_rack_app(coerce_query_params: true, schema: open_api_3_schema)
    header "Content-Type", "application/json"
    get "/string_params_coercer", { "integer_1" => "1" }
    assert_equal 200, last_response.status
  end

  it "still raises an error if query param coercion is not possible" do
    @app = new_rack_app(coerce_query_params: false, schema: open_api_3_schema)
    header "Content-Type", "application/json"
    get "/string_params_coercer", { "integer_1" => "1" }

    assert_equal 400, last_response.status
    assert_match(/expected integer, but received String:/i, last_response.body)
  end

  it "passes through a valid request for OpenAPI3" do
    check_parameter = lambda { |env|
      assert_equal 3, env['committee.query_hash']['limit'] # 5.0.x-
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, schema: open_api_3_schema)
    get "/characters?limit=3"
    assert_equal 200, last_response.status
  end

  it "detects an invalid request for OpenAPI" do
    @app = new_rack_app(schema: open_api_3_schema)
    get "/characters?limit=foo"

    assert_equal 400, last_response.status
    assert_match(/expected integer, but received String: \\"foo\\"/i, last_response.body)
  end

  it "ignores errors when ignore_error: true" do
    @app = new_rack_app(schema: open_api_3_schema, ignore_error: true)
    get "/characters?limit=foo"

    assert_equal 200, last_response.status
  end

  it "coerce string to integer" do
    check_parameter_string = lambda { |env|
      assert env['committee.params']['integer'].is_a?(Integer)
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter_string, schema: open_api_3_schema, coerce_path_params: true)
    get "/coerce_path_params/1"
  end

  it "coerces path params even when query param coercion is disabled" do
    check_parameter_string = lambda { |env|
      assert env['committee.path_hash']['integer'].is_a?(Integer)
      assert env['committee.params']['integer'].is_a?(Integer)
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter_string, schema: open_api_3_schema, coerce_path_params: true, coerce_query_params: false)
    get "/coerce_path_params/1"
    assert_equal 200, last_response.status
  end

  it "does not coerce path params when path coercion is disabled even if query coercion is enabled" do
    @app = new_rack_app(schema: open_api_3_schema, coerce_path_params: false, coerce_query_params: true)
    get "/coerce_path_params/1"

    assert_equal 400, last_response.status
    assert_match(/integer/i, last_response.body)
  end

  [true, false].each do |deserialize_parameters|
    it "decodes path params with deserialize_parameters=#{deserialize_parameters}" do
      parameter = { 'name' => 'at', 'in' => 'path', 'required' => true, 'schema' => { 'type' => 'string', 'format' => 'date-time' } }
      check_parameter = lambda { |env|
        assert_equal DateTime.new(2026, 1, 2, 3, 4, 5), env['committee.path_hash']['at']
        assert_equal DateTime.new(2026, 1, 2, 3, 4, 5), env['committee.params']['at']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: path_param_schema(parameter), deserialize_parameters: deserialize_parameters)

      get "/paths/2026-01-02T03%3A04%3A05Z"

      assert_equal 200, last_response.status, last_response.body
    end
  end

  describe 'serialized path parameters' do
    [
      ['simple', false, '1,2'],
      ['label', false, '.1,2'],
      ['label', true, '.1.2'],
      ['matrix', false, ';ids=1,2'],
      ['matrix', true, ';ids=1;ids=2'],
    ].each do |style, explode, value|
      it "deserializes and validates #{style} array with explode=#{explode}" do
        parameter = { 'name' => 'ids', 'in' => 'path', 'required' => true, 'style' => style, 'explode' => explode, 'schema' => { 'type' => 'array', 'items' => { 'type' => 'integer' } }, }
        check_parameter = lambda { |env|
          assert_equal [1, 2], env['committee.path_hash']['ids']
          assert_equal [1, 2], env['committee.params']['ids']
          [200, {}, []]
        }
        @app = new_rack_app_with_lambda(check_parameter, schema: path_param_schema(parameter))

        get "/paths/#{value}"

        assert_equal 200, last_response.status
      end
    end

    [
      ['simple', false, 'role,admin,status,active'],
      ['simple', true, 'role=admin,status=active'],
      ['label', false, '.role,admin,status,active'],
      ['label', true, '.role=admin.status=active'],
      ['matrix', false, ';filter=role,admin,status,active'],
      ['matrix', true, ';role=admin;status=active'],
    ].each do |style, explode, value|
      it "deserializes and validates #{style} object with explode=#{explode}" do
        parameter = { 'name' => 'filter', 'in' => 'path', 'required' => true, 'style' => style, 'explode' => explode, 'schema' => { 'type' => 'object', 'required' => ['role', 'status'], 'properties' => { 'role' => { 'type' => 'string' }, 'status' => { 'type' => 'string' } } }, }
        check_parameter = lambda { |env|
          assert_equal({ 'role' => 'admin', 'status' => 'active' }, env['committee.path_hash']['filter'])
          [200, {}, []]
        }
        @app = new_rack_app_with_lambda(check_parameter, schema: path_param_schema(parameter))

        get "/paths/#{value}"

        assert_equal 200, last_response.status
      end
    end

    [
      ['array', { 'type' => 'array', 'items' => { 'type' => 'integer' } }, '1,2,3', []],
      ['object', { 'type' => 'object', 'properties' => { 'role' => { 'type' => 'string' } } }, 'role,admin', {}],
    ].each do |type, schema, value, empty_value|
      it "rejects a compact matrix #{type} with a missing or incorrect prefix" do
        parameter = { 'name' => 'id', 'in' => 'path', 'required' => true, 'style' => 'matrix', 'explode' => false, 'schema' => schema }
        @app = new_rack_app(schema: path_param_schema(parameter))

        [value, ";other=#{value}", ";id-other=#{value}"].each do |invalid_value|
          get "/paths/#{invalid_value}"

          assert_equal 400, last_response.status, last_response.body
          assert_match(/invalid matrix #{type}/, last_response.body)
        end
      end

      it "accepts an empty compact matrix #{type}" do
        parameter = { 'name' => 'id', 'in' => 'path', 'required' => true, 'style' => 'matrix', 'explode' => false, 'schema' => schema }
        check_parameter = lambda { |env|
          assert_equal empty_value, env['committee.path_hash']['id']
          [200, {}, []]
        }
        @app = new_rack_app_with_lambda(check_parameter, schema: path_param_schema(parameter))

        [';id', ';id='].each do |empty_parameter|
          get "/paths/#{empty_parameter}"

          assert_equal 200, last_response.status, last_response.body
        end
      end
    end

    it 'decodes the items after splitting them' do
      parameter = { 'name' => 'tags', 'in' => 'path', 'required' => true, 'schema' => { 'type' => 'array', 'items' => { 'type' => 'string' } }, }
      check_parameter = lambda { |env|
        assert_equal ['a,b', 'c'], env['committee.path_hash']['tags']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: path_param_schema(parameter))

      get '/paths/a%2Cb,c'

      assert_equal 200, last_response.status, last_response.body
    end

    it 'rejects an invalid item after deserialization' do
      parameter = { 'name' => 'ids', 'in' => 'path', 'required' => true, 'style' => 'simple', 'schema' => { 'type' => 'array', 'items' => { 'type' => 'integer' } }, }
      @app = new_rack_app(schema: path_param_schema(parameter))

      get '/paths/1,invalid'

      assert_equal 400, last_response.status
      assert_match(/integer/, last_response.body)
    end

    it 'deserializes a path item parameter before validation' do
      parameter = { 'name' => 'ids', 'in' => 'path', 'required' => true, 'schema' => { 'type' => 'array', 'items' => { 'type' => 'integer' } }, }
      document = query_param_document(parameter)
      path_item = document['paths'].delete('/events')
      path_item['parameters'] = path_item['get'].delete('parameters')
      document['paths']['/paths/{ids}'] = path_item
      schema = Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
      check_parameter = lambda { |env|
        assert_equal [1, 2], env['committee.path_hash']['ids']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: schema)

      get '/paths/1,2'

      assert_equal 200, last_response.status
    end
  end

  describe 'path item parameters' do
    [
      ['query', 'form', 'committee.query_hash'],
      ['header', 'simple', 'committee.headers'],
    ].each do |location, style, hash_key|
      it "deserializes and validates a path item #{location} array" do
        parameter = { 'name' => 'ids', 'in' => location, 'required' => true, 'style' => style, 'explode' => false, 'schema' => { 'type' => 'array', 'items' => { 'type' => 'integer' } }, }
        document = query_param_document(parameter)
        path_item = document['paths']['/events']
        path_item['parameters'] = path_item['get'].delete('parameters')
        schema = Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
        check_parameter = lambda { |env|
          assert_equal [1, 2, 3], env[hash_key]['ids']
          [200, {}, []]
        }
        @app = new_rack_app_with_lambda(check_parameter, schema: schema, check_header: true)

        if location == 'query'
          get '/events?ids=1,2,3'
        else
          header 'ids', '1,2,3'
          get '/events'
        end

        assert_equal 200, last_response.status
      end
    end
  end

  describe "overwrite same parameter (old rule)" do
    # (high priority) path_hash_key -> request_body_hash -> query_param
    it "set query parameter to committee.params and query hash" do
      @app = new_rack_app_with_lambda(lambda do |env|
        assert_equal env['committee.params']['integer'], 42
        assert_equal env['committee.params'][:integer], 42
        assert_equal env['committee.query_hash']['integer'], 42
        # assert_equal env['rack.request.query_hash'][:integer], 42 # this isn't hash indifferent hash because we use rack.request.query_hash
        [204, {}, []]
      end, schema: open_api_3_schema, parameter_overwrite_by_rails_rule: false)

      header "Content-Type", "application/json"
      post '/overwrite_same_parameter?integer=42'
      assert_equal 204, last_response.status
    end

    it "request body precedence over query parameter" do
      @app = new_rack_app_with_lambda(lambda do |env|
        assert_equal env['committee.params']['integer'], 21
        assert_equal env['committee.params'][:integer], 21
        assert_equal env['committee.request_body_hash']['integer'], 21
        assert_equal env['committee.request_body_hash'][:integer], 21
        assert_equal env['committee.query_hash']['integer'], 42
        [204, {}, []]
      end, schema: open_api_3_schema, parameter_overwrite_by_rails_rule: false)

      params = { integer: 21 }

      header "Content-Type", "application/json"
      post '/overwrite_same_parameter?integer=42', JSON.generate(params)
      assert_equal 204, last_response.status
    end

    it "path parameter precedence over request body" do
      @app = new_rack_app_with_lambda(lambda do |env|
        assert_equal env['committee.params']['integer'], 84
        assert_equal env['committee.params'][:integer], 84
        assert_equal env['committee.path_hash']['integer'], 84
        assert_equal env['committee.path_hash'][:integer], 84
        assert_equal env['committee.request_body_hash']['integer'], 21
        assert_equal env['committee.request_body_hash'][:integer], 21
        assert_equal env['committee.query_hash']['integer'], 42
        # assert_equal env['rack.request.query_hash'][:integer], 21 # this isn't hash indifferent hash because we use rack.request.query_hash
        [204, {}, []]
      end, schema: open_api_3_schema, parameter_overwrite_by_rails_rule: false)

      params = { integer: 21 }

      header "Content-Type", "application/json"
      post '/overwrite_same_parameter/84?integer=42', JSON.generate(params)
      assert_equal 204, last_response.status
    end
  end

  describe "overwrite same parameter (new rule and seme to Rails)" do
    # (high priority) path_hash_key -> query_param -> request_body_hash
    it "set request body to committee.params and query hash" do
      @app = new_rack_app_with_lambda(lambda do |env|
        assert_equal env['committee.params']['integer'], 21
        assert_equal env['committee.params'][:integer], 21
        assert_equal env['committee.request_body_hash']['integer'], 21
        assert_equal env['committee.request_body_hash'][:integer], 21
        [204, {}, []]
      end, schema: open_api_3_schema)

      params = { integer: 21 }

      header "Content-Type", "application/json"
      post '/overwrite_same_parameter', JSON.generate(params)
      assert_equal 204, last_response.status
    end

    it "query parameter precedence over request body" do
      @app = new_rack_app_with_lambda(lambda do |env|
        assert_equal env['committee.params']['integer'], 42
        assert_equal env['committee.params'][:integer], 42
        assert_equal env['committee.request_body_hash']['integer'], 21
        assert_equal env['committee.request_body_hash'][:integer], 21
        assert_equal env['committee.query_hash']['integer'], 42
        [204, {}, []]
      end, schema: open_api_3_schema)

      params = { integer: 21 }

      header "Content-Type", "application/json"
      post '/overwrite_same_parameter?integer=42', JSON.generate(params)
      assert_equal 204, last_response.status
    end

    it "path path parameter precedence over query parameter" do
      @app = new_rack_app_with_lambda(lambda do |env|
        assert_equal env['committee.params']['integer'], 84
        assert_equal env['committee.params'][:integer], 84
        assert_equal env['committee.request_body_hash']['integer'], 21
        assert_equal env['committee.request_body_hash'][:integer], 21
        assert_equal env['committee.query_hash']['integer'], 42
        assert_equal env['committee.path_hash']['integer'], 84
        assert_equal env['committee.path_hash'][:integer], 84
        [204, {}, []]
      end, schema: open_api_3_schema)

      params = { integer: 21 }

      header "Content-Type", "application/json"
      post '/overwrite_same_parameter/84?integer=42', JSON.generate(params)
      assert_equal 204, last_response.status
    end
  end

  it "unpacker test" do
    @app = new_rack_app_with_lambda(lambda do |env|
      assert_equal '21', env['committee.params']['integer'] # query parameter has precedence
      assert_equal '21', env['committee.params'][:integer]
      assert_equal '21', env['rack.request.query_hash']['integer']
      assert_equal 42, env['committee.request_body_hash']['integer']
      [204, {}, []]
    end, schema: open_api_3_schema, raise: true)

    header "Content-Type", "application/x-www-form-urlencoded"
    post '/validate?integer=21', "integer=42"
    assert_equal 204, last_response.status
  end

  it "OpenAPI3 validates a trace request" do
    @app = new_rack_app(schema: open_api_3_schema, raise: true)

    custom_request('TRACE', "/characters")

    assert_equal 200, last_response.status
  end

  describe 'check header' do
    [
      { check_header: true, description: 'valid value', value: 1, expected: { status: 200 } },
      { check_header: true, description: 'missing value', value: nil, expected: { status: 400, error: 'missing required parameters: integer' } },
      { check_header: true, description: 'invalid value', value: 'x', expected: { status: 400, error: 'expected integer, but received String: \\"x\\"' } },

      { check_header: false, description: 'valid value', value: 1, expected: { status: 200 } },
      { check_header: false, description: 'missing value', value: nil, expected: { status: 200 } },
      { check_header: false, description: 'invalid value', value: 'x', expected: { status: 200 } },
    ].each do |h|
      check_header = h[:check_header]
      description = h[:description]
      value = h[:value]
      expected = h[:expected]
      describe "when #{check_header}" do
        %w(get post put patch delete options).each do |method|
          describe method do
            describe description do
              it (expected[:error].nil? ? 'should pass' : 'should fail') do
                @app = new_rack_app(schema: open_api_3_schema, check_header: check_header)

                header 'integer', value
                send(method, "/header")

                assert_equal expected[:status], last_response.status
                assert_match(expected[:error], last_response.body) if expected[:error]
              end
            end
          end
        end
      end
    end
  end

  it 'deserializes header arrays regardless of the case used in the schema' do
    parameter = { 'name' => 'X-Ids', 'in' => 'header', 'required' => true, 'schema' => { 'type' => 'array', 'items' => { 'type' => 'integer' } }, }
    check_parameter = lambda { |env|
      assert_equal [1, 2], env['committee.headers']['X-Ids']
      refute env['committee.headers'].key?('X-IDS')
      assert_equal '1,2', env['HTTP_X_IDS']
      [200, {}, []]
    }
    @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(parameter))

    header 'X-Ids', '1,2'
    get '/events'

    assert_equal 200, last_response.status
  end

  describe ':accept_request_filter' do
    [
      { description: 'when not specified, includes everything', accept_request_filter: nil, expected: { status: 400 } },
      { description: 'when predicate matches, performs validation', accept_request_filter: ->(request) { request.path.start_with?('/v1/c') }, expected: { status: 400 } },
      { description: 'when predicate does not match, skips validation', accept_request_filter: ->(request) { request.path.start_with?('/v1/x') }, expected: { status: 200 } },
    ].each do |h|
      description = h[:description]
      accept_request_filter = h[:accept_request_filter]
      expected = h[:expected]
      it description do
        @app = new_rack_app(prefix: '/v1', schema: open_api_3_schema, accept_request_filter: accept_request_filter)

        post 'v1/characters', JSON.generate(string_post_1: 1)

        assert_equal expected[:status], last_response.status
      end
    end
  end

  it 'does not suppress application error' do
    @app = new_rack_app_with_lambda(lambda { |_|
      JSON.load('-') # invalid json
    }, schema: open_api_3_schema, raise: true)

    assert_raises(JSON::ParserError) do
      get "/error", nil
    end
  end

  describe ':strict_query_params option' do
    it 'allows unknown query params when strict_query_params is false' do
      @app = new_rack_app(schema: open_api_3_schema, strict_query_params: false)
      get "/characters", { limit: 10, unknown_param: "value" }
      assert_equal 200, last_response.status
    end

    it 'rejects unknown query params when strict_query_params is true' do
      @app = new_rack_app(schema: open_api_3_schema, strict_query_params: true)
      get "/characters", { limit: 10, unknown_param: "value" }
      assert_equal 400, last_response.status
      assert_match(/unknown_param/, last_response.body)
    end

    it 'preserves query params for the error handler and app when ignoring strict errors' do
      observed_values = []
      error_handler = lambda { |_error, env|
        observed_values << env.fetch('committee.query_hash', {})['unknown']
      }
      check_parameter = lambda { |env|
        observed_values << env.fetch('committee.query_hash', {})['unknown']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: open_api_3_schema, strict_query_params: true, ignore_error: true, error_handler: error_handler)

      get '/characters?limit=10&unknown=value'

      assert_equal 200, last_response.status
      assert_equal ['value', 'value'], observed_values
    end

    it 'allows defined query params when strict_query_params is true' do
      @app = new_rack_app(schema: open_api_3_schema, strict_query_params: true)
      get "/characters", { limit: 10, school_name: "test" }
      assert_equal 200, last_response.status
    end

    it 'allows query params declared on the path item' do
      parameter = { 'name' => 'page', 'in' => 'query', 'schema' => { 'type' => 'integer' } }
      document = query_param_document(parameter)
      path_item = document['paths']['/events']
      path_item['parameters'] = path_item['get'].delete('parameters')
      schema = Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
      check_parameter = lambda { |env|
        assert_equal 2, env['committee.query_hash']['page']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: schema, strict_query_params: true)

      get '/events?page=2'
      assert_equal 200, last_response.status, last_response.body

      get '/events?page=2&unknown=value'
      assert_equal 400, last_response.status
      assert_match(/Unknown query parameter\(s\): unknown/, last_response.body)
    end

    it 'assigns query params matching patternProperties to an exploded object param' do
      document = query_param_document({ 'name' => 'page', 'in' => 'query', 'schema' => { 'type' => 'integer' } })
      document['openapi'] = '3.1.0'
      filters = { 'type' => 'object', 'patternProperties' => { '^score_(gteq|lteq)$' => { 'type' => 'integer' } }, 'additionalProperties' => false }
      document['paths']['/events']['get']['parameters'] << { 'name' => 'filters', 'in' => 'query', 'style' => 'form', 'explode' => true, 'schema' => filters }
      schema = Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
      check_parameter = lambda { |env|
        assert_equal({ 'page' => 1, 'filters' => { 'score_gteq' => 50 } }, env['committee.query_hash'])
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: schema, strict_query_params: true, coerce_query_params: true)

      get '/events?page=1&score_gteq=50'
      assert_equal 200, last_response.status, last_response.body

      get '/events?page=1&score_gteq=abc'
      assert_equal 400, last_response.status
      assert_match(/expected integer, but received String: \\"abc\\"/, last_response.body)

      get '/events?page=1&score_gteq=50&foo=1'
      assert_equal 400, last_response.status
      assert_match(/Unknown query parameter\(s\): foo\b/, last_response.body)
    end

    it 'keeps headers out of a header object whose properties or patternProperties name them' do
      meta = { 'type' => 'object', 'properties' => { 'X-Trace' => { 'type' => 'string' } }, 'patternProperties' => { '^X-' => { 'type' => 'string' } } }
      document = query_param_document({ 'name' => 'X-Meta', 'in' => 'header', 'schema' => meta })
      document['openapi'] = '3.1.0'
      schema = Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
      check_parameter = lambda { |env|
        headers = env['committee.headers']
        header = ->(name) { headers.find { |key, _| key.casecmp?(name) }&.last }
        assert_equal({ 'source' => 'web' }, headers['X-Meta'])
        assert_equal 'abc', header.('X-Request-Id'), 'a header matching the pattern stays at the top level'
        assert_equal 't1', header.('X-Trace'), 'a header named like a property stays at the top level'
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: schema)

      header 'X-Meta', 'source,web'
      header 'X-Request-Id', 'abc'
      header 'X-Trace', 't1'
      get '/events'
      assert_equal 200, last_response.status, last_response.body
    end

    [true, false].each do |deserialize_parameters|
      it "does not treat GET body keys as unknown query params with deserialize_parameters=#{deserialize_parameters}" do
        parameter = { 'name' => 'page', 'in' => 'query', 'schema' => { 'type' => 'integer' } }
        check_parameter = lambda { |env|
          assert_equal 2, env['committee.query_hash']['page']
          assert_equal 'value', env['committee.request_body_hash']['body_only']
          [200, {}, []]
        }
        @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(parameter), strict_query_params: true, allow_get_body: true, deserialize_parameters: deserialize_parameters)
        header 'Content-Type', 'application/json'
        body = JSON.generate(page: 2, body_only: 'value')

        get '/events?page=1', {}, { input: body }
        assert_equal 200, last_response.status, last_response.body

        get '/events?page=1&body_only=from_query', {}, { input: body }
        assert_equal 400, last_response.status
        assert_match(/Unknown query parameter\(s\): body_only/, last_response.body)
      end
    end

    it 'does not treat form body keys as unknown query params' do
      parameter = { 'name' => 'page', 'in' => 'query', 'schema' => { 'type' => 'integer' } }
      document = query_param_document(parameter)
      path_item = document['paths']['/events']
      path_item['post'] = path_item.delete('get')
      path_item['post']['requestBody'] = { 'content' => { 'application/x-www-form-urlencoded' => { 'schema' => { 'type' => 'object', 'properties' => { 'body_only' => { 'type' => 'string' } } }, }, }, }
      schema = Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
      check_parameter = lambda { |env|
        assert_equal 2, env['committee.query_hash']['page']
        assert_equal 'value', env['committee.request_body_hash']['body_only']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: schema, strict_query_params: true, allow_non_get_query_params: true)
      header 'Content-Type', 'application/x-www-form-urlencoded'

      post '/events?page=1', 'page=2&body_only=value'
      assert_equal 200, last_response.status, last_response.body

      post '/events?page=1&body_only=from_query', 'page=2&body_only=value'
      assert_equal 400, last_response.status
      assert_match(/Unknown query parameter\(s\): body_only/, last_response.body)
    end

    it 'allows deserialized bracket-named query params' do
      check_parameter = lambda { |env|
        assert_equal '/test', env['committee.query_hash']['filter[slug]']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(bracket_notation_query_parameter), strict_query_params: true)

      get '/events?filter[slug]=/test'

      assert_equal 200, last_response.status, last_response.body
    end

    { 'filter' => 'filter[a]=bad', 'filter[slug]' => 'filter[slug][]=bad' }.each do |name, query|
      it "preserves body overrides while checking serialized query param #{name}" do
        parameter = { 'name' => name, 'in' => 'query', 'style' => 'form', 'explode' => false, 'schema' => { 'type' => 'object', 'properties' => { 'a' => { 'type' => 'string' } } }, }
        check_parameter = lambda { |env|
          assert_equal({ 'a' => 'ok' }, env['committee.query_hash'][name])
          [200, {}, []]
        }
        @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(parameter), strict_query_params: true, allow_get_body: true)
        header 'Content-Type', 'application/json'

        get "/events?#{query}", {}, { input: JSON.generate(name => 'a,ok') }

        assert_equal 200, last_response.status, last_response.body
      end
    end

    it 'does not check unknown query params when query params are disabled' do
      parameter = { 'name' => 'page', 'in' => 'query', 'schema' => { 'type' => 'integer' } }
      check_parameter = lambda { |env|
        assert_equal({ 'body_only' => 'value' }, env['committee.query_hash'])
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(parameter), strict_query_params: true, allow_query_params: false, allow_get_body: true)
      header 'Content-Type', 'application/json'

      get '/events?unknown=value', {}, { input: JSON.generate(body_only: 'value') }

      assert_equal 200, last_response.status, last_response.body
    end

    it 'handles empty query params when strict_query_params is true' do
      @app = new_rack_app(schema: open_api_3_schema, strict_query_params: true)
      get "/characters"
      assert_equal 200, last_response.status
    end

    it 'rejects multiple unknown query params' do
      @app = new_rack_app(schema: open_api_3_schema, strict_query_params: true)
      get "/characters", { limit: 10, unknown1: "a", unknown2: "b" }
      assert_equal 400, last_response.status
      assert_match(/unknown1/, last_response.body)
      assert_match(/unknown2/, last_response.body)
    end

    it 'allows partial query params (only some defined params)' do
      @app = new_rack_app(schema: open_api_3_schema, strict_query_params: true)
      get "/characters", { limit: 10 }
      assert_equal 200, last_response.status
    end

    it 'works with POST requests that have query params' do
      @app = new_rack_app(schema: open_api_3_schema, strict_query_params: true)
      header "Content-Type", "application/json"
      post "/additional_properties?first_name=test&unknown=value", JSON.generate(last_name: "test")
      assert_equal 400, last_response.status
      assert_match(/unknown/, last_response.body)
    end

    it 'allows defined query params in POST requests' do
      @app = new_rack_app(schema: open_api_3_schema, strict_query_params: true)
      header "Content-Type", "application/json"
      post "/additional_properties?first_name=test", JSON.generate(last_name: "test")
      assert_equal 200, last_response.status
    end

    it 'works with DELETE requests' do
      @app = new_rack_app(schema: open_api_3_schema, strict_query_params: true)
      delete "/characters?limit=10"
      assert_equal 200, last_response.status
    end

    it 'rejects unknown query params in DELETE requests' do
      @app = new_rack_app(schema: open_api_3_schema, strict_query_params: true)
      delete "/characters?limit=10&unknown=value"
      assert_equal 400, last_response.status
      assert_match(/unknown/, last_response.body)
    end

    it 'works with HEAD requests' do
      @app = new_rack_app(schema: open_api_3_schema, strict_query_params: true)
      head "/characters?limit=10"
      assert_equal 200, last_response.status
    end

    it 'rejects unknown query params in HEAD requests' do
      @app = new_rack_app(schema: open_api_3_schema, strict_query_params: true)
      head "/characters?limit=10&unknown=value"
      assert_equal 400, last_response.status
    end
  end

  describe 'exploded array query params' do
    before do
      @parameter = { 'name' => 'ids', 'in' => 'query', 'required' => true, 'schema' => { 'type' => 'array', 'items' => { 'type' => 'integer' } }, }
    end

    it 'preserves repeated values with the default serialization' do
      check_parameter = lambda { |env|
        assert_equal [1, 2], env['committee.query_hash']['ids']
        assert_equal '2', env['rack.request.query_hash']['ids']
        assert_equal 'last', env['committee.query_hash']['unknown']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(@parameter))

      get '/events?ids=1&ids=2&unknown=first&unknown=last'

      assert_equal 200, last_response.status
    end

    ['array', ['array', 'null']].each do |type|
      [[nil, nil], ['form', true], ['pipeDelimited', true], ['spaceDelimited', true]].each do |style, explode|
        it "preserves repeated query values for type=#{type.inspect}, style=#{style.inspect}, explode=#{explode.inspect}" do
          @parameter.merge!('style' => style, 'explode' => explode)
          @parameter['schema']['type'] = type
          document = query_param_document(@parameter)
          document['openapi'] = '3.1.0'
          schema = Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
          check_parameter = lambda { |env|
            assert_equal [1, 2], env['committee.query_hash']['ids']
            assert_equal [1, 2], env['committee.params']['ids']
            assert_equal '2', env['rack.request.query_hash']['ids']
            [200, {}, []]
          }
          @app = new_rack_app_with_lambda(check_parameter, schema: schema)

          get '/events?ids=1&ids=2'

          assert_equal 200, last_response.status, last_response.body

          get '/events?ids=invalid&ids=2'

          assert_equal 400, last_response.status
        end
      end
    end

    it 'preserves decoded values with explicit form style and explode=true' do
      @parameter.merge!('style' => 'form', 'explode' => true, 'schema' => { 'type' => 'array', 'items' => { 'type' => 'string' } })
      check_parameter = lambda { |env|
        assert_equal ['a,b', 'c&d', 'a b', ''], env['committee.query_hash']['ids']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(@parameter))

      get '/events?%69ds=a%2Cb&ids=c%26d&ids=a+b&ids='

      assert_equal 200, last_response.status
    end

    it 'validates every repeated value' do
      @app = new_rack_app(schema: query_param_schema(@parameter))

      get '/events?ids=invalid&ids=2'

      assert_equal 400, last_response.status
    end

    it 'continues to support single values and Rack array notation' do
      expected = nil
      check_parameter = lambda { |env|
        assert_equal expected, env['committee.query_hash']['ids']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(@parameter))

      { 'ids=1' => [1], 'ids[]=1&ids[]=2' => [1, 2] }.each do |query, values|
        expected = values
        get "/events?#{query}"
        assert_equal 200, last_response.status
      end
    end

    it 'does not deserialize repeated values when deserialization is disabled' do
      @app = new_rack_app(schema: query_param_schema(@parameter), deserialize_parameters: false)

      get '/events?ids=1&ids=2'

      assert_equal 400, last_response.status
    end

    it 'does not restore query parameters when query parameters are disabled' do
      @app = new_rack_app(schema: query_param_schema(@parameter), allow_query_params: false)

      get '/events?ids=1&ids=2'

      assert_equal 400, last_response.status
    end

    it 'preserves GET body precedence with allow_get_body' do
      check_parameter = lambda { |env|
        assert_equal [3], env['committee.query_hash']['ids']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(@parameter), allow_get_body: true)

      get '/events?ids=1&ids=2', {}, { input: { ids: '3' }.to_json, 'CONTENT_TYPE' => 'application/json' }

      assert_equal 200, last_response.status
    end

    it 'preserves form body precedence with allow_non_get_query_params' do
      document = query_param_document(@parameter)
      document['paths']['/events']['post'] = document['paths']['/events'].delete('get')
      schema = Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
      check_parameter = lambda { |env|
        assert_equal [3], env['committee.query_hash']['ids']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: schema, allow_non_get_query_params: true)

      post '/events?ids=1&ids=2', { ids: '3' }

      assert_equal 200, last_response.status
    end
  end

  describe 'bracket-style query params' do
    it 'deserializes array params whose name ends with brackets' do
      parameter = { 'name' => 'ids[]', 'in' => 'query', 'required' => true, 'schema' => { 'type' => 'array', 'items' => { 'type' => 'integer' } }, }
      check_parameter = lambda { |env|
        assert_equal [1, 2], env['committee.query_hash']['ids[]']
        assert_equal ['1', '2'], env['rack.request.query_hash']['ids']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(parameter))

      get '/events?ids[]=1&ids[]=2'

      assert_equal 200, last_response.status
    end

    it 'returns a bad request for query parameters with invalid UTF-8 bytes' do
      parameter = { 'name' => 'query_string', 'in' => 'query', 'required' => true, 'schema' => { 'type' => 'string', 'maxLength' => 10, 'pattern' => '^[A-Z]+$' }, }
      @app = new_rack_app(schema: query_param_schema(parameter))

      get '/events?query_string=%c0%af'

      assert_equal 400, last_response.status
    end

    it 'validates query params declared with bracket notation names' do
      check_parameter = lambda { |env|
        assert_equal '/test', env['committee.query_hash']['filter[slug]']
        refute env['committee.query_hash'].key?('filter')
        [200, {}, []]
      }

      @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(bracket_notation_query_parameter))

      get '/events?filter[slug]=%2Ftest'

      assert_equal 200, last_response.status
    end

    it 'rejects unknown nested query params with strict_query_params' do
      @app = new_rack_app(schema: query_param_schema(bracket_notation_query_parameter), strict_query_params: true)

      get '/events?filter[slug]=%2Ftest&filter[status]=active'

      assert_equal 400, last_response.status
      assert_match(/filter\[status\]/, last_response.body)
    end

    it 'continues to support deepObject query params from Rack nested hashes' do
      check_parameter = lambda { |env|
        assert_equal '/test', env['committee.query_hash']['filter']['slug']
        [200, {}, []]
      }

      @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(deep_object_query_parameter))

      get '/events?filter[slug]=%2Ftest'

      assert_equal 200, last_response.status
    end
  end

  describe "OpenAPI 3.1" do
    it "coerces query params with array-form type" do
      check_parameter = lambda { |env|
        assert_equal 5, env['committee.query_hash']['limit']
        assert_equal [1, 2], env['committee.query_hash']['ids']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: open_api_3_1_schema)

      get "/search", limit: "5", ids: "1,2"

      assert_equal 200, last_response.status
    end

    it "applies constraints after coercing array-form type" do
      @app = new_rack_app(schema: open_api_3_1_schema, raise: true)
      assert_raises(Committee::InvalidRequest) { get "/search", limit: "0" }
    end

    it "coerces path params with array-form type" do
      check_parameter = lambda { |env|
        assert_equal 42, env['committee.path_hash']['id']
        [200, {}, []]
      }
      @app = new_rack_app_with_lambda(check_parameter, schema: open_api_3_1_schema)

      get "/items/42"

      assert_equal 200, last_response.status
    end

    it "accepts a valid request body" do
      @app = new_rack_app(schema: open_api_3_1_schema)
      header "Content-Type", "application/json"
      post "/items", JSON.generate(ValidItem)
      assert_equal 200, last_response.status
    end

    it "rejects a const mismatch" do
      @app = new_rack_app(schema: open_api_3_1_schema, raise: true)
      header "Content-Type", "application/json"
      e = assert_raises(Committee::InvalidRequest) { post "/items", JSON.generate(ValidItem.merge("kind" => "gadget")) }
      assert_match(/const/, e.message)
    end

    it "rejects a value at a numeric exclusive bound" do
      @app = new_rack_app(schema: open_api_3_1_schema, raise: true)
      header "Content-Type", "application/json"
      assert_raises(Committee::InvalidRequest) { post "/items", JSON.generate(ValidItem.merge("rating" => 5)) }
    end

    it "rejects a prefixItems position mismatch" do
      @app = new_rack_app(schema: open_api_3_1_schema, raise: true)
      header "Content-Type", "application/json"
      assert_raises(Committee::InvalidRequest) { post "/items", JSON.generate(ValidItem.merge("point" => ["a", "b"])) }
    end

    it "rejects a non-null value outside array-form type" do
      @app = new_rack_app(schema: open_api_3_1_schema, raise: true)
      header "Content-Type", "application/json"
      assert_raises(Committee::InvalidRequest) { post "/items", JSON.generate(ValidItem.merge("name" => 1)) }
    end

    it "routes a path item referenced from components.pathItems" do
      @app = new_rack_app(schema: open_api_3_1_schema, strict: true)
      get "/reusable"
      assert_equal 200, last_response.status
    end

    it "does not route webhooks" do
      @app = new_rack_app(schema: open_api_3_1_schema, strict: true)
      header "Content-Type", "application/json"
      post "/newItem", JSON.generate(ValidItem)
      assert_equal 404, last_response.status
    end

    # array-form type is a 3.1 form, but openapi_parser validates it in any version
    it "deserializes array-form type in 3.0 documents" do
      check_parameter = lambda { |env|
        assert_equal [1, 2], env['committee.query_hash']['ids']
        [200, {}, []]
      }
      parameter = { 'name' => 'ids', 'in' => 'query', 'style' => 'form', 'explode' => false, 'schema' => { 'type' => ['array', 'null'], 'items' => { 'type' => 'integer' } } }
      @app = new_rack_app_with_lambda(check_parameter, schema: query_param_schema(parameter))

      get "/events?ids=1,2"

      assert_equal 200, last_response.status
    end
  end

  describe "OpenAPI 3.2" do
    it "accepts a valid query request body" do
      @app = new_rack_app(schema: open_api_3_2_schema, raise: true)
      custom_request("QUERY", "/items", {}, { input: JSON.generate("name" => "a", "limit" => 1), "CONTENT_TYPE" => "application/json" })
      assert_equal 200, last_response.status
    end

    it "rejects an invalid query request body" do
      @app = new_rack_app(schema: open_api_3_2_schema, raise: true)
      assert_raises(Committee::InvalidRequest) do
        custom_request("QUERY", "/items", {}, { input: JSON.generate("name" => "a", "limit" => 0), "CONTENT_TYPE" => "application/json" })
      end
    end

    it "checks the Content-Type of a query request" do
      @app = new_rack_app(schema: open_api_3_2_schema, raise: true)
      e = assert_raises(Committee::InvalidRequest) do
        custom_request("QUERY", "/items", {}, { input: "name=a", "CONTENT_TYPE" => "text/plain" })
      end
      assert_match(/Content-Type/, e.message)
    end

    it "routes additionalOperations by exact method case" do
      @app = new_rack_app(schema: open_api_3_2_schema, raise: true, strict: true)
      custom_request("PURGE", "/items?older_than=5")
      assert_equal 200, last_response.status
      # rack-test upcases the method unless REQUEST_METHOD is set directly
      custom_request("purge", "/items?scope=all", {}, { "REQUEST_METHOD" => "purge" })
      assert_equal 200, last_response.status
      assert_raises(Committee::InvalidRequest) { custom_request("purge", "/items?older_than=5", {}, { "REQUEST_METHOD" => "purge" }) }
    end

    it "does not route a custom method that differs only in case" do
      @app = new_rack_app(schema: open_api_3_2_schema, strict: true)
      custom_request("search", "/items", {}, { "REQUEST_METHOD" => "search" })
      assert_equal 404, last_response.status
    end

    it "routes a custom method that differs from a standard method only in case" do
      @app = new_rack_app(schema: open_api_3_2_schema, raise: true, strict: true)
      custom_request("Get", "/versions?custom=a", {}, { "REQUEST_METHOD" => "Get" })
      assert_equal 200, last_response.status
      assert_raises(Committee::InvalidRequest) { custom_request("Get", "/versions?standard=a", {}, { "REQUEST_METHOD" => "Get" }) }
      get "/versions?standard=a"
      assert_equal 200, last_response.status
      assert_raises(Committee::InvalidRequest) { get "/versions?custom=a" }
    end

    it "ignores a trace requestBody" do
      @app = new_rack_app(schema: open_api_3_2_schema, raise: true, strict: true)
      custom_request("TRACE", "/items")
      assert_equal 200, last_response.status
    end

    it "validates additionalOperations parameters" do
      @app = new_rack_app(schema: open_api_3_2_schema, raise: true)
      assert_raises(Committee::InvalidRequest) { custom_request("PURGE", "/items?older_than=x") }
    end

    it "validates the body of an additionalOperations request" do
      @app = new_rack_app(schema: open_api_3_2_schema, raise: true)
      custom_request("SEARCH", "/items", {}, { input: JSON.generate("name" => "a"), "CONTENT_TYPE" => "application/json" })
      assert_equal 200, last_response.status
      assert_raises(Committee::InvalidRequest) do
        custom_request("SEARCH", "/items", {}, { input: JSON.generate("name" => "a", "limit" => 0), "CONTENT_TYPE" => "application/json" })
      end
    end

    it "checks the Content-Type of an additionalOperations request" do
      @app = new_rack_app(schema: open_api_3_2_schema, raise: true)
      e = assert_raises(Committee::InvalidRequest) do
        custom_request("SEARCH", "/items", {}, { input: "name=a", "CONTENT_TYPE" => "text/plain" })
      end
      assert_match(/Content-Type/, e.message)
    end

    it "falls back to the discriminator defaultMapping" do
      @app = new_rack_app(schema: open_api_3_2_schema, raise: true)
      header "Content-Type", "application/json"
      post "/pets", JSON.generate("name" => "felix")
      assert_equal 200, last_response.status
      e = assert_raises(Committee::InvalidRequest) { post "/pets", JSON.generate({}) }
      assert_match(/name/, e.message)
    end

    it "validates a request body referenced from components.mediaTypes" do
      @app = new_rack_app(schema: open_api_3_2_schema, raise: true)
      header "Content-Type", "application/json"
      post "/shared", JSON.generate("name" => "a")
      assert_equal 200, last_response.status
      assert_raises(Committee::InvalidRequest) { post "/shared", JSON.generate("name" => 1) }
    end

    # openapi_parser doesn't validate in: querystring yet
    it "skips querystring parameters" do
      @app = new_rack_app(schema: open_api_3_2_schema, raise: true)
      get "/filter"
      assert_equal 200, last_response.status
    end

    it "does not route query or additionalOperations in earlier documents" do
      @app = new_rack_app(schema: open_api_3_2_as_3_1_schema, strict: true)
      header "Content-Type", "application/json"
      custom_request("QUERY", "/items", {}, { input: JSON.generate("name" => "a") })
      assert_equal 404, last_response.status
      custom_request("PURGE", "/items")
      assert_equal 404, last_response.status
    end

    it "routes query and additionalOperations in earlier documents with allow_3_2_features" do
      @app = new_rack_app(schema: open_api_3_2_as_3_1_schema(allow_3_2_features: true), raise: true, strict: true)
      header "Content-Type", "application/json"
      assert_raises(Committee::InvalidRequest) { custom_request("QUERY", "/items", {}, { input: JSON.generate("name" => "a", "limit" => 0) }) }
      custom_request("PURGE", "/items")
      assert_equal 200, last_response.status
    end
  end

  private

  def new_rack_app(options = {})
    new_rack_app_with_lambda(lambda { |_|
      [200, {}, []]
    }, options)
  end

  def new_rack_app_with_lambda(check_lambda, options = {})
    Rack::Builder.new {
      use Committee::Middleware::RequestValidation, options
      run check_lambda
    }
  end

  def open_api_3_2_as_3_1_schema(parser_options = {})
    Committee::Drivers.load_from_data(open_api_3_2_data.merge("openapi" => "3.1.0"), nil, parser_options: { strict_reference_validation: true }.merge(parser_options))
  end

  def query_param_schema(parameter)
    Committee::Drivers.load_from_data(query_param_document(parameter), nil, parser_options: { strict_reference_validation: true })
  end

  def delete_body_schema(version, required: true, declared: true)
    document = query_param_document('name' => 'limit', 'in' => 'query', 'schema' => { 'type' => 'integer' })
    document['openapi'] = version
    operation = document['paths']['/events'].delete('get')
    document['paths']['/events']['delete'] = operation
    if declared
      operation['requestBody'] = { 'required' => required, 'content' => { 'application/json' => { 'schema' => { 'type' => 'object', 'required' => ['reason'], 'properties' => { 'reason' => { 'type' => 'string' } } }, }, }, }
    end
    Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
  end

  def text_body_schema
    document = open_api_3_data
    document['paths']['/characters']['post']['requestBody']['content'] = { 'text/plain' => { 'schema' => { 'type' => 'string', 'minLength' => 3 } } }
    Committee::Drivers.load_from_data(document, open_api_3_schema_path, parser_options: { strict_reference_validation: true })
  end

  def array_body_schema
    Committee::Drivers.load_from_data(array_body_document, nil, parser_options: { strict_reference_validation: true })
  end

  def sequential_request_schema(content_type, version: '3.2.0', type: 'array', method: 'post')
    document = array_body_document
    document['openapi'] = version
    operation = document['paths']['/numbers'].delete('post')
    document['paths']['/numbers'][method] = operation
    body_schema = { 'type' => type }
    body_schema.merge!('maxItems' => 2, 'items' => { 'type' => 'object', 'required' => ['a'] }) if type == 'array'
    operation['requestBody']['content'] = { content_type => { 'schema' => body_schema } }
    Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
  end

  def array_body_document
    {
      'openapi' => '3.0.3',
      'info' => { 'title' => 'test', 'version' => '1.0.0' },
      'paths' => {
        '/numbers' => {
          'post' => {
            'requestBody' => {
              'required' => true,
              'content' => {
                'application/json' => { 'schema' => { 'type' => 'array', 'items' => { 'type' => 'integer' } } },
              },
            },
            'responses' => { '200' => { 'description' => 'ok' } },
          },
        },
      },
    }
  end

  def path_param_schema(parameter)
    document = query_param_document(parameter)
    document['paths']["/paths/{#{parameter['name']}}"] = document['paths'].delete('/events')
    Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
  end

  def bracket_notation_query_parameter
    {
      'name' => 'filter[slug]',
      'in' => 'query',
      'required' => true,
      'schema' => { 'type' => 'string' },
    }
  end

  def deep_object_query_parameter
    {
      'name' => 'filter',
      'in' => 'query',
      'required' => true,
      'style' => 'deepObject',
      'explode' => true,
      'schema' => {
        'type' => 'object',
        'required' => ['slug'],
        'properties' => {
          'slug' => { 'type' => 'string' },
        },
      },
    }
  end

  def query_param_document(parameter)
    {
      'openapi' => '3.0.3',
      'info' => { 'title' => 'test', 'version' => '1.0.0' },
      'paths' => {
        '/events' => {
          'get' => {
            'parameters' => [parameter],
            'responses' => {
              '200' => {
                'description' => 'ok',
              },
            },
          },
        },
      },
    }
  end
end
