# frozen_string_literal: true

require "test_helper"

describe Committee::Middleware::RequestValidation do
  include Rack::Test::Methods

  def app
    @app
  end

  ARRAY_PROPERTY = [{ "update_time" => "2016-04-01T16:00:00.000+09:00", "per_page" => 1, "nested_coercer_object" => { "update_time" => "2016-04-01T16:00:00.000+09:00", "threshold" => 1.5 }, "nested_no_coercer_object" => { "per_page" => 1, "threshold" => 1.5 }, "nested_coercer_array" => [{ "update_time" => "2016-04-01T16:00:00.000+09:00", "threshold" => 1.5 }], "nested_no_coercer_array" => [{ "per_page" => 1, "threshold" => 1.5 }], "integer_array" => [1, 2, 3], "datetime_array" => ["2016-04-01T16:00:00.000+09:00", "2016-04-01T17:00:00.000+09:00", "2016-04-01T18:00:00.000+09:00"] }, { "update_time" => "2016-04-01T16:00:00.000+09:00", "per_page" => 1, "threshold" => 1.5 }, { "threshold" => 1.5, "per_page" => 1 }]

  it "passes through a valid request" do
    @app = new_rack_app(schema: hyper_schema)
    params = { "name" => "cloudnasium" }
    header "Content-Type", "application/json"
    post "/apps", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  it "accepts a JSON request through Rack::Lint" do
    app = Rack::Lint.new(new_rack_app(schema: hyper_schema))
    env = Rack::MockRequest.env_for("/apps", method: "POST", input: '{"name":"cloudnasium"}', "CONTENT_TYPE" => "application/json")

    status, _headers, body = app.call(env)

    assert_equal 200, status
    body.close if body.respond_to?(:close)
  end

  it "returns a validation error through Rack::Lint" do
    app = Rack::Lint.new(new_rack_app(schema: hyper_schema))
    env = Rack::MockRequest.env_for("/apps", method: "POST", input: "{", "CONTENT_TYPE" => "application/json")

    status, headers, body = app.call(env)

    assert_equal 400, status
    assert_equal "application/json", headers["content-type"]
    body.close if body.respond_to?(:close)
  end

  it "accepts an empty optional body through Rack::Lint" do
    app = Rack::Lint.new(new_rack_app(schema: hyper_schema))
    env = Rack::MockRequest.env_for("/apps", method: "POST", input: "", "CONTENT_TYPE" => "text/plain")

    status, _headers, body = app.call(env)

    assert_equal 200, status
    body.close if body.respond_to?(:close)
  end

  it "doesn't call error_handler (has a arg) when request is valid" do
    called_error = false
    pr = ->(_e) { called_error = true }
    @app = new_rack_app(schema: hyper_schema, error_handler: pr)
    params = { "name" => "cloudnasium" }
    header "Content-Type", "application/json"
    post "/apps", JSON.generate(params)
    assert !called_error
  end

  it "doesn't call error_handler (has 2 args) when request is valid" do
    called_error = false
    pr = ->(_e, _env) { called_error = true }
    @app = new_rack_app(schema: hyper_schema, error_handler: pr)
    params = { "name" => "cloudnasium" }
    header "Content-Type", "application/json"
    post "/apps", JSON.generate(params)
    assert !called_error
  end

  it "passes given a datetime and with coerce_date_times enabled on GET endpoint" do
    key_name = "update_time"
    params = { key_name => "2016-04-01T16:00:00.000+09:00", "query" => "cloudnasium" }

    check_parameter = lambda { |env|
      assert_equal DateTime, env['rack.request.query_hash'][key_name].class
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, coerce_date_times: true, schema: hyper_schema)

    get "/search/apps", params
    assert_equal 200, last_response.status
  end

  it "passes a nested object with recursive option" do
    key_name = "update_time"
    params = { key_name => "2016-04-01T16:00:00.000+09:00", "query" => "cloudnasium", "array_property" => ARRAY_PROPERTY }

    check_parameter = lambda { |env|
      hash = env['rack.request.query_hash']
      assert_equal DateTime, hash['array_property'].first['update_time'].class
      assert_equal 1, hash['array_property'].first['per_page']
      assert_equal DateTime, hash['array_property'].first['nested_coercer_object']['update_time'].class
      assert_equal 1, hash['array_property'].first['nested_no_coercer_object']['per_page']
      assert_equal 2, hash['array_property'].first['integer_array'][1]
      assert_equal DateTime, hash['array_property'].first['datetime_array'][0].class
      assert_equal DateTime, hash[key_name].class
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, coerce_query_params: true, coerce_recursive: true, coerce_date_times: true, schema: hyper_schema)

    get "/search/apps", params
    assert_equal 200, last_response.status
  end

  it "passes a nested object with coerce_recursive false" do
    key_name = "update_time"
    params = { key_name => "2016-04-01T16:00:00.000+09:00", "query" => "cloudnasium", "array_property" => ARRAY_PROPERTY }

    @app = new_rack_app(coerce_query_params: true, coerce_date_times: true, coerce_recursive: false, schema: hyper_schema)

    get "/search/apps", params
    assert_equal 400, last_response.status # schema expect integer but we don't convert string to integer, so 400
  end

  it "passes a nested object with coerce_recursive default(true)" do
    key_name = "update_time"
    params = { key_name => "2016-04-01T16:00:00.000+09:00", "query" => "cloudnasium", "array_property" => ARRAY_PROPERTY }

    @app = new_rack_app(coerce_query_params: true, coerce_date_times: true, schema: hyper_schema)

    get "/search/apps", params
    assert_equal 200, last_response.status # schema expect integer but we don't convert string to integer, so 400
  end

  it "passes given a nested datetime and with coerce_recursive=true and coerce_date_times=true on POST endpoint" do
    key_name = "update_time"
    params = { key_name => "2016-04-01T16:00:00.000+09:00", "array_property" => ARRAY_PROPERTY }

    check_parameter = lambda { |env|
      hash = env['committee.params']
      assert_equal DateTime, hash['array_property'].first['update_time'].class
      assert_equal 1, hash['array_property'].first['per_page']
      assert_equal DateTime, hash['array_property'].first['nested_coercer_object']['update_time'].class
      assert_equal 1, hash['array_property'].first['nested_no_coercer_object']['per_page']
      assert_equal 2, hash['array_property'].first['integer_array'][1]
      assert_equal DateTime, hash['array_property'].first['datetime_array'][0].class
      assert_equal DateTime, env['committee.params'][key_name].class
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, coerce_date_times: true, coerce_recursive: true, schema: hyper_schema)

    header "Content-Type", "application/json"
    post "/apps", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  it "passes given a nested datetime and with coerce_recursive=true and coerce_date_times=true on POST endpoint" do
    key_name = "update_time"
    params = { key_name => "2016-04-01T16:00:00.000+09:00", "array_property" => ARRAY_PROPERTY }

    check_parameter = lambda { |env|
      hash = env['committee.params']
      assert_equal String, hash['array_property'].first['update_time'].class
      assert_equal 1, hash['array_property'].first['per_page']
      assert_equal String, hash['array_property'].first['nested_coercer_object']['update_time'].class
      assert_equal 1, hash['array_property'].first['nested_no_coercer_object']['per_page']
      assert_equal 2, hash['array_property'].first['integer_array'][1]
      assert_equal String, hash['array_property'].first['datetime_array'][0].class
      assert_equal String, env['committee.params'][key_name].class
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, schema: hyper_schema)

    header "Content-Type", "application/json"
    post "/apps", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  it "passes given a nested datetime and with coerce_recursive=false and coerce_date_times=true on POST endpoint" do
    key_name = "update_time"
    params = { key_name => "2016-04-01T16:00:00.000+09:00", "array_property" => ARRAY_PROPERTY }

    check_parameter = lambda { |env|
      hash = env['committee.params']
      assert_equal String, hash['array_property'].first['update_time'].class
      assert_equal 1, hash['array_property'].first['per_page']
      assert_equal String, hash['array_property'].first['nested_coercer_object']['update_time'].class
      assert_equal 1, hash['array_property'].first['nested_no_coercer_object']['per_page']
      assert_equal 2, hash['array_property'].first['integer_array'][1]
      assert_equal String, hash['array_property'].first['datetime_array'][0].class
      assert_equal DateTime, env['committee.params'][key_name].class
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, coerce_date_times: true, coerce_recursive: false, schema: hyper_schema)

    header "Content-Type", "application/json"
    post "/apps", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  it "passes given a nested datetime and with coerce_recursive=false and coerce_date_times=false on POST endpoint" do
    key_name = "update_time"
    params = { key_name => "2016-04-01T16:00:00.000+09:00", "array_property" => ARRAY_PROPERTY }

    check_parameter = lambda { |env|
      hash = env['committee.params']
      assert_equal String, hash['array_property'].first['update_time'].class
      assert_equal 1, hash['array_property'].first['per_page']
      assert_equal String, hash['array_property'].first['nested_coercer_object']['update_time'].class
      assert_equal 1, hash['array_property'].first['nested_no_coercer_object']['per_page']
      assert_equal 2, hash['array_property'].first['integer_array'][1]
      assert_equal String, hash['array_property'].first['datetime_array'][0].class
      assert_equal String, env['committee.params'][key_name].class
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, schema: hyper_schema)

    header "Content-Type", "application/json"
    post "/apps", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  it "passes given an invalid datetime string with coerce_date_times enabled" do
    @app = new_rack_app(coerce_date_times: true, schema: hyper_schema)
    params = { "update_time" => "invalid_datetime_format" }
    header "Content-Type", "application/json"
    post "/apps", JSON.generate(params)
    assert_equal 400, last_response.status
    assert_match(/invalid request/i, last_response.body)
  end

  it "passes with coerce_date_times enabled and without a schema for a link" do
    @app = new_rack_app(coerce_date_times: true, schema: hyper_schema)
    header "Content-Type", "application/json"
    get "/apps", JSON.generate({})
    assert_equal 200, last_response.status
  end

  it "detects an invalid request" do
    @app = new_rack_app(schema: hyper_schema)
    header "Content-Type", "application/json"
    params = { "name" => 1 }
    post "/apps", JSON.generate(params)
    assert_equal 400, last_response.status
    assert_match(/invalid request/i, last_response.body)
  end

  it "ignores errors when ignore_error: true" do
    @app = new_rack_app(schema: hyper_schema, ignore_error: true)
    header "Content-Type", "application/json"
    params = { "name" => 1 }
    post "/apps", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  it "calls error_handler (has two args) when request is invalid" do
    called_err = nil
    pr = ->(e, _env) { called_err = e }
    @app = new_rack_app(schema: hyper_schema, error_handler: pr)
    header "Content-Type", "application/json"
    params = { "name" => 1 }
    post "/apps", JSON.generate(params)
    assert_kind_of Committee::InvalidRequest, called_err
  end

  it "rescues JSON errors" do
    @app = new_rack_app(schema: hyper_schema)
    header "Content-Type", "application/json"
    post "/apps", "{x:y}"
    assert_equal 400, last_response.status
    assert_match(/valid json/i, last_response.body)
  end

  it "calls error_handler (has two args) when it rescues JSON errors" do
    called_err = nil
    pr = ->(e, _env) { called_err = e }
    @app = new_rack_app(schema: hyper_schema, error_handler: pr)
    header "Content-Type", "application/json"
    post "/apps", "{x:y}"
    assert_kind_of JSON::ParserError, called_err
  end

  it "takes a prefix" do
    @app = new_rack_app(prefix: "/v1", schema: hyper_schema)
    params = { "name" => "cloudnasium" }
    header "Content-Type", "application/json"
    post "/v1/apps", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  [
    [:hyper_schema, "apps", "name"],
    [:open_api_2_schema, "api/pets", "name"],
    [:open_api_3_schema, "characters", "string_post_1"],
  ].each do |schema_method, path, property|
    ["/v1/", "/"].product([false, true]).each do |prefix, strict|
      it "validates #{schema_method} requests with prefix #{prefix.inspect} and strict #{strict}" do
        @app = new_rack_app(prefix: prefix, schema: send(schema_method), strict: strict)
        header "Content-Type", "application/json"

        post "#{prefix}#{path}", JSON.generate({ property => "cloudnasium" })
        assert_equal 200, last_response.status

        post "#{prefix}#{path}", JSON.generate({ property => 1 })
        assert_equal 400, last_response.status
      end
    end
  end

  it "ignores paths outside the prefix" do
    @app = new_rack_app(prefix: "/v1", schema: hyper_schema)
    header "Content-Type", "text/html"
    get "/hello"
    assert_equal 200, last_response.status
  end

  it "ignores similar prefix paths outside the prefix in strict mode" do
    @app = new_rack_app(prefix: "/v1", schema: hyper_schema, strict: true)
    header "Content-Type", "application/json"
    post "/v11/apps", JSON.generate({ "name" => 1 })
    assert_equal 200, last_response.status
  end

  it "routes to paths not in schema" do
    @app = new_rack_app(schema: hyper_schema)
    get "/not-a-resource"
    assert_equal 200, last_response.status
  end

  it "doesn't route to paths not in schema when in strict mode" do
    @app = new_rack_app(schema: hyper_schema, strict: true)
    get "/not-a-resource"
    assert_equal 404, last_response.status
  end

  it "preserves JSON parser details when raising errors" do
    called_err = nil
    pr = ->(e, _env) { called_err = e }
    @app = new_rack_app(raise: true, schema: hyper_schema, error_handler: pr)
    header "Content-Type", "application/json"
    error = assert_raises(Committee::InvalidRequest) do
      post "/apps", "{x:y}"
    end

    assert_kind_of JSON::ParserError, called_err
    assert_equal called_err.message, error.message
    assert_same called_err, error.original_error
    assert_same called_err, error.cause
  end

  it "optionally skip content_type check" do
    @app = new_rack_app(check_content_type: false, schema: hyper_schema)
    params = { "name" => "cloudnasium" }
    header "Content-Type", "text/html"
    post "/apps", JSON.generate(params)
    assert_equal 200, last_response.status
  end

  it "optionally coerces query params" do
    @app = new_rack_app(coerce_query_params: true, schema: hyper_schema)
    header "Content-Type", "application/json"
    get "/search/apps", { "per_page" => "10", "query" => "cloudnasium" }
    assert_equal 200, last_response.status
  end

  it "still raises an error if query param coercion is not possible" do
    @app = new_rack_app(coerce_query_params: true, schema: hyper_schema)
    header "Content-Type", "application/json"
    get "/search/apps", { "per_page" => "foo", "query" => "cloudnasium" }
    assert_equal 400, last_response.status
    assert_match(/invalid request/i, last_response.body)
  end

  it "passes through a valid request for OpenAPI" do
    check_parameter = lambda { |env|
      assert_equal 3, env['rack.request.query_hash']['limit']
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, schema: open_api_2_schema)
    get "/api/pets?limit=3", nil, { "HTTP_AUTH_TOKEN" => "xxx" }
    assert_equal 200, last_response.status
  end

  it "coerce form params" do
    check_parameter = lambda { |env|
      assert_equal 3, env['committee.params']['age']
      assert_equal 3, env['committee.request_body_hash']['age']
      [200, {}, []]
    }

    @app = new_rack_app_with_lambda(check_parameter, schema: open_api_2_form_schema, raise: true, allow_form_params: true, coerce_form_params: true)
    header "Content-Type", "application/x-www-form-urlencoded"
    post "/api/pets", "age=3&name=ab"
    assert_equal 200, last_response.status
  end

  it "detects an invalid request for OpenAPI" do
    @app = new_rack_app(schema: open_api_2_schema)
    get "/api/pets?limit=foo", nil, { "HTTP_AUTH_TOKEN" => "xxx" }
    assert_equal 400, last_response.status
    assert_match(/invalid request/i, last_response.body)
  end

  it "passes through a valid request for OpenAPI including path parameters" do
    @app = new_rack_app(schema: open_api_2_schema)
    # not that ID is expect to be an integer
    get "/api/pets/123"
    assert_equal 200, last_response.status
  end

  it "detects an invalid request for OpenAPI including path parameters" do
    @app = new_rack_app(schema: open_api_2_schema)
    # not that ID is expect to be an integer
    get "/api/pets/not-integer"
    assert_equal 400, last_response.status
    assert_match(/invalid request/i, last_response.body)
  end

  it "OpenAPI3 pass through a valid request" do
    @app = new_rack_app(schema: open_api_3_schema)
    get "/characters"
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

  it "not exist path and options" do
    options = { coerce_form_params: true, coerce_date_times: true, coerce_query_params: true, coerce_path_params: true, coerce_recursive: true }

    @app = new_rack_app({ schema: hyper_schema }.merge(options))
    header "Content-Type", "application/x-www-form-urlencoded"
    post "/unknown"
    assert_equal 200, last_response.status
  end

  describe "Rack parameter parsing" do
    [
      [:hyper_schema, "/search/apps", "/apps"],
      [:open_api_2_schema, "/api/pets", "/api/pets"],
      [:open_api_3_schema, "/characters", "/characters"],
    ].each do |schema_method, query_path, form_path|
      { query: query_path, form: form_path }.each do |source, path|
        {
          "conflicting types" => "limit=1&limit[a]=2",
          "invalid percent encoding" => "limit=%",
        }.each do |description, parameters|
          it "returns bad_request for #{description} in #{schema_method} #{source} parameters" do
            errors = []
            error_handler = ->(error, env) { errors << [error, env] }
            app = new_rack_app(schema: send(schema_method), check_content_type: false, coerce_query_params: true, error_handler: error_handler)
            env = parameter_env(path, source, parameters)

            status, _headers, body = app.call(env)

            assert_equal 400, status
            assert_equal "bad_request", JSON.parse(body.join).fetch("id")
            assert_equal 1, errors.size
            assert_kind_of Committee::BadRequest, errors.first[0]
            assert_same env, errors.first[1]
          end
        end
      end
    end

    [
      [:hyper_schema, "/search/apps", :query, "limit=1&limit[a]=2"],
      [:open_api_3_schema, "/characters", :form, "limit=%"],
    ].each do |schema_method, path, source, parameters|
      it "raises the handled error for malformed #{source} parameters with raise: true" do
        errors = []
        error_handler = ->(error, env) { errors << [error, env] }
        app = new_rack_app(schema: send(schema_method), check_content_type: false, coerce_query_params: true, raise: true, error_handler: error_handler)
        env = parameter_env(path, source, parameters)

        error = assert_raises(Committee::BadRequest) { app.call(env) }

        assert_equal 1, errors.size
        assert_same error, errors.first[0]
        assert_same env, errors.first[1]
      end

      it "calls the app for malformed #{source} parameters with ignore_error: true" do
        errors = []
        requests = []
        error_handler = ->(error, env) { errors << [error, env] }
        check_parameter = lambda { |env|
          requests << env
          [200, {}, []]
        }
        app = new_rack_app_with_lambda(check_parameter, schema: send(schema_method), check_content_type: false, coerce_query_params: true, ignore_error: true, error_handler: error_handler)
        env = parameter_env(path, source, parameters)

        status, _headers, _body = app.call(env)

        assert_equal 200, status
        assert_equal 1, requests.size
        assert_same env, requests.first
        assert_equal 1, errors.size
        assert_kind_of Committee::BadRequest, errors.first[0]
        assert_same env, errors.first[1]
      end
    end

    it "handles malformed form parameters parsed by allow_non_get_query_params" do
      app = new_rack_app(schema: hyper_schema, check_content_type: false, allow_form_params: false, allow_non_get_query_params: true)
      env = parameter_env("/apps", :form, "limit=1&limit[a]=2")

      status, _headers, body = app.call(env)

      assert_equal 400, status
      assert_equal "bad_request", JSON.parse(body.join).fetch("id")
    end

    it "preserves malformed form input for the app with ignore_error and allow_non_get_query_params" do
      parameters = "limit=1&limit[a]=2"
      check_parameter = lambda { |env|
        assert_equal parameters, env["rack.input"].read
        [200, {}, []]
      }
      app = new_rack_app_with_lambda(check_parameter, schema: hyper_schema, check_content_type: false, ignore_error: true, allow_non_get_query_params: true)

      status, _headers, _body = app.call(parameter_env("/apps", :form, parameters))

      assert_equal 200, status
    end

    it "handles query parameters exceeding Rack's depth limit" do
      errors = []
      app = new_rack_app(schema: open_api_3_schema, error_handler: ->(error, _env) { errors << error })
      parameters = "limit#{'[a]' * (Rack::Utils.param_depth_limit + 1)}=1"

      status, _headers, body = app.call(parameter_env("/characters", :query, parameters))

      assert_equal 400, status
      assert_equal "bad_request", JSON.parse(body.join).fetch("id")
      assert_equal 1, errors.size
      assert_kind_of Committee::BadRequest, errors.first
    end

    it "handles malformed query parameters parsed after HyperSchema validation" do
      errors = []
      app = new_rack_app(schema: hyper_schema, allow_query_params: false, coerce_query_params: false, error_handler: ->(error, _env) { errors << error })

      status, _headers, body = app.call(parameter_env("/apps", :query, "limit=%"))

      assert_equal 400, status
      assert_equal "bad_request", JSON.parse(body.join).fetch("id")
      assert_equal 1, errors.size
      assert_kind_of Committee::BadRequest, errors.first
    end

    it "does not parse disabled query and form parameters in OpenAPI3 deserialization" do
      errors = []
      app = new_rack_app(schema: open_api_3_schema, check_content_type: false, allow_form_params: false, allow_query_params: false, allow_non_get_query_params: true, error_handler: ->(error, _env) { errors << error })
      env = parameter_env("/characters", :form, "limit=1&limit[a]=2").merge("QUERY_STRING" => "limit=%")

      status, _headers, _body = app.call(env)

      assert_equal 200, status
      assert_empty errors
    end

    [ArgumentError, TypeError].each do |error_class|
      it "propagates #{error_class} raised by the app" do
        error = error_class.new("application error")
        errors = []
        app = new_rack_app_with_lambda(->(_env) { raise error }, schema: hyper_schema, error_handler: ->(handled_error, _env) { errors << handled_error })

        raised_error = assert_raises(error_class) { app.call(Rack::MockRequest.env_for("/apps")) }

        assert_same error, raised_error
        assert_empty errors
      end
    end
  end

  describe ':accept_request_filter' do
    [
      { description: 'when not specified, includes everything', accept_request_filter: nil, expected: { status: 400 } },
      { description: 'when predicate matches, performs validation', accept_request_filter: ->(request) { request.path.start_with?('/v1/a') }, expected: { status: 400 } },
      { description: 'when predicate does not match, skips validation', accept_request_filter: ->(request) { request.path.start_with?('/v1/x') }, expected: { status: 200 } },
    ].each do |h|
      description = h[:description]
      accept_request_filter = h[:accept_request_filter]
      expected = h[:expected]
      it description do
        @app = new_rack_app(prefix: '/v1', schema: hyper_schema, accept_request_filter: accept_request_filter)

        post '/v1/apps', '{x:y}'

        assert_equal expected[:status], last_response.status
      end
    end
  end

  it "OpenAPI2 decodes path params" do
    parameter = { "name" => "email", "in" => "path", "required" => true, "type" => "string", "format" => "email" }
    schema = Committee::Drivers.load_from_data({ "swagger" => "2.0", "consumes" => ["application/json"], "produces" => ["application/json"], "definitions" => {}, "paths" => { "/users/{email}" => { "get" => { "parameters" => [parameter], "responses" => { "200" => { "description" => "ok" } } } } } })
    check_parameter = lambda { |env|
      assert_equal "a@example.com", env["committee.params"]["email"]
      [200, {}, []]
    }
    @app = new_rack_app_with_lambda(check_parameter, schema: schema)

    get "/users/a%40example.com"

    assert_equal 200, last_response.status, last_response.body
  end

  private

  def parameter_env(path, source, parameters)
    if source == :query
      Rack::MockRequest.env_for(path).merge("QUERY_STRING" => parameters)
    else
      Rack::MockRequest.env_for(path, method: "POST", input: parameters, "CONTENT_TYPE" => "application/x-www-form-urlencoded")
    end
  end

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
end
