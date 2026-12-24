# frozen_string_literal: true

require "test_helper"

describe Committee::Middleware::ResponseValidation do
  include Rack::Test::Methods

  CHARACTERS_RESPONSE = { "Otonokizaka" => ["Honoka.Kousaka"] }

  def app
    @app
  end

  it "passes through a valid response" do
    @app = new_response_rack(JSON.generate(CHARACTERS_RESPONSE), {}, schema: open_api_3_schema)
    get "/characters"
    assert_equal 200, last_response.status
  end

  describe "sequential JSON response bodies" do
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
        chunks = [body[0, 5].freeze, body[5..].b.freeze]
        schema = sequential_response_schema(content_type)
        @app = Rack::Builder.new {
          use Committee::Middleware::ResponseValidation, schema: schema
          run ->(_) { [200, { 'content-type' => "#{content_type}; charset=utf-8" }, chunks] }
        }

        status, _headers, response = @app.call(Rack::MockRequest.env_for('/records'))
        assert_equal 200, status
        response.each_with_index { |chunk, index| assert_same chunks[index], chunk }

        chunks.replace([encode.call([first, '{}'])])
        status, _headers, response = @app.call(Rack::MockRequest.env_for('/records'))
        assert_equal 500, status
        assert_match(/required.*a/i, response.join)

        chunks.replace([encode.call([first, '{'])])
        status, _headers, response = @app.call(Rack::MockRequest.env_for('/records'))
        assert_equal 500, status
        assert_equal "Response wasn't valid JSON.", JSON.parse(response.join)['message']

        chunks.replace([encode.call([first, '{"a":2}', '{"a":3}'])])
        status, _headers, _response = @app.call(Rack::MockRequest.env_for('/records'))
        assert_equal 500, status
      end
    end

    it "treats an empty sequential JSON response as an empty array" do
      @app = new_response_rack('', {}, { schema: sequential_response_schema('application/jsonl') }, { content_type: 'application/jsonl' })

      get '/records'

      assert_equal 200, last_response.status, last_response.body
    end

    it "keeps sequential JSON response bodies raw before OpenAPI 3.2" do
      body = "{\"a\":1}\n{\"a\":2}\n"
      @app = new_response_rack(body, {}, { schema: sequential_response_schema('application/jsonl', version: '3.1.0', type: 'string') }, { content_type: 'application/jsonl' })

      get '/records'

      assert_equal 200, last_response.status, last_response.body
      assert_equal body, last_response.body
    end

    it "uses sequential JSON mapping when parse_response_by_content_type is false" do
      body = "{\"a\":1}\n{\"a\":2}\n"
      @app = new_response_rack(body, {}, { schema: sequential_response_schema('application/jsonl'), parse_response_by_content_type: false }, { content_type: 'application/jsonl' })

      get '/records'

      assert_equal 200, last_response.status, last_response.body
    end

    it "lets custom parsers handle sequential JSON responses" do
      parsed_body = nil
      parser = ->(body) { parsed_body = body; [{ 'a' => 1 }] }
      @app = new_response_rack('custom format', {}, { schema: sequential_response_schema('application/jsonl'), streaming_content_parsers: { 'application/jsonl' => parser } }, { content_type: 'application/jsonl' })

      get '/records'

      assert_equal 200, last_response.status
      assert_equal 'custom format', last_response.body
      assert_equal 'custom format', parsed_body
    end
  end

  it "passes through mixed encoding chunks" do
    chunks = ['{"Otonokizaka":["あ'.freeze, "い".b.freeze, 'う"]}'.freeze]
    @app = Rack::Builder.new {
      use Committee::Middleware::ResponseValidation, schema: open_api_3_schema, raise: true
      run ->(_) { [200, { "content-type" => "application/json" }, chunks] }
    }

    status, _headers, response_body = @app.call(Rack::MockRequest.env_for("/characters"))

    assert_equal 200, status
    response_body.each_with_index { |chunk, index| assert_same chunks[index], chunk }
    assert_equal [Encoding::UTF_8, Encoding::BINARY, Encoding::UTF_8], chunks.map(&:encoding)
  end

  it "passes through a Rack 3 call-only response body" do
    content = JSON.generate(CHARACTERS_RESPONSE)
    body = Object.new
    body.define_singleton_method(:call) { |stream| stream.write(content) }
    @app = Rack::Builder.new {
      use Committee::Middleware::ResponseValidation, { schema: open_api_3_schema }
      run ->(_) { [200, { "content-type" => "application/json" }, body] }
    }

    status, _headers, response_body = @app.call(Rack::MockRequest.env_for("/characters"))
    output = StringIO.new
    response_body.call(output)

    assert_equal 200, status
    assert_equal content, output.string
  end

  it "preserves a one-shot response body after validation" do
    content = JSON.generate(CHARACTERS_RESPONSE)
    chunks = [content]
    each_calls = 0
    body = Rack::BodyProxy.new(Enumerator.new do |yielder|
      each_calls += 1
      chunks.each { |chunk| yielder << chunk }
      chunks.clear
    end) {}
    @app = Rack::Builder.new {
      use Committee::Middleware::ResponseValidation, { schema: open_api_3_schema }
      run ->(_) { [200, { "Content-Type" => "application/json" }, body] }
    }

    status, _headers, response_body = @app.call(Rack::MockRequest.env_for("/characters"))

    assert_equal 200, status
    assert_equal content, response_body.each.to_a.join
    assert_equal 1, each_calls
    response_body.close if response_body.respond_to?(:close)
    assert body.closed?
  end

  it "passes through a valid response with content-type (lower-case)" do
    status = 200
    headers = { "content-type" => "application/json" }
    response = JSON.generate(CHARACTERS_RESPONSE)

    @app = Rack::Builder.new {
      use Committee::Middleware::ResponseValidation, { schema: open_api_3_schema }
      run lambda { |_|
        [status, headers, [response]]
      }
    }

    get "/characters"
    assert_equal 200, last_response.status
  end

  it "passes through a valid response with a +json content-type" do
    @app = new_response_rack(JSON.generate(CHARACTERS_RESPONSE), { "Content-Type" => "application/problem+json; charset=utf-8" }, schema: open_api_3_schema, parse_response_by_content_type: true,)

    get "/characters"
    assert_equal 200, last_response.status
  end

  it "passes through a invalid json" do
    @app = new_response_rack("not_json", {}, schema: open_api_3_schema)

    get "/characters"

    assert_equal 500, last_response.status
    assert_equal "{\"id\":\"invalid_response\",\"message\":\"Response wasn't valid JSON.\"}", last_response.body
  end

  it "passes through a invalid json with ignore_error option" do
    @app = new_response_rack("not_json", {}, schema: open_api_3_schema, ignore_error: true)

    get "/characters"

    assert_equal 200, last_response.status
  end

  it "passes through a invalid json with parse_response_by_content_type option" do
    @app = new_response_rack("csv response", { "Content-Type" => "test/csv" }, schema: open_api_3_schema, parse_response_by_content_type: true)

    get "/csv"

    assert_equal 200, last_response.status
  end

  it "passes through not definition" do
    @app = new_response_rack(JSON.generate(CHARACTERS_RESPONSE), {}, schema: open_api_3_schema)
    get "/no_data"
    assert_equal 200, last_response.status
  end

  it "detects a response invalid due to schema" do
    @app = new_response_rack("[]", {}, schema: open_api_3_schema, raise: true)

    e = assert_raises(Committee::InvalidResponse) {
      get "/characters"
    }

    assert_match(/expected object, but received Array: /i, e.message)
  end

  it "passes through a 204 (no content) response" do
    @app = new_response_rack("", {}, { schema: open_api_3_schema }, { status: 204 })
    post "/validate"
    assert_equal 204, last_response.status
  end

  it "passes through a 304 (not modified) response" do
    @app = new_response_rack("", {}, { schema: open_api_3_schema }, { status: 304 })
    post "/validate"
    assert_equal 304, last_response.status
  end

  it "passes through a valid response with prefix" do
    @app = new_response_rack(JSON.generate(CHARACTERS_RESPONSE), {}, schema: open_api_3_schema, prefix: "/v1")
    get "/v1/characters"
    assert_equal 200, last_response.status
  end

  it "passes through a invalid json with prefix" do
    @app = new_response_rack("not_json", {}, schema: open_api_3_schema, prefix: "/v1")

    get "/v1/characters"

    assert_equal 500, last_response.status
    assert_equal "{\"id\":\"invalid_response\",\"message\":\"Response wasn't valid JSON.\"}", last_response.body
  end

  it "rescues JSON errors" do
    @app = new_response_rack("_42", {}, schema: open_api_3_schema, raise: true)
    assert_raises(Committee::InvalidResponse) do
      get "/characters"
    end
  end

  it "not parameter request" do
    @app = new_response_rack({ integer: '1' }.to_json, {}, schema: open_api_3_schema, raise: true)

    assert_raises(Committee::InvalidResponse) do
      patch "/validate_no_parameter", { no_schema: 'no' }
    end
  end

  ['/characters', '/validate_response_array'].each do |path|
    it "rejects empty JSON responses for #{path}" do
      @app = new_response_rack("", {}, schema: open_api_3_schema, validate_success_only: false)
      get path

      assert_equal 500, last_response.status
      assert_equal "Response wasn't valid JSON.", JSON.parse(last_response.body)['message']
    end
  end

  it "preserves empty HEAD responses and validates their headers" do
    document = open_api_3_data
    document['paths']['/characters']['head']['responses']['200']['headers'] = { 'X-Status' => { 'required' => true, 'schema' => { 'type' => 'string', 'enum' => ['ok'] } }, }
    schema = Committee::Drivers.load_from_data(document, open_api_3_schema_path, parser_options: { strict_reference_validation: true })
    response_headers = { 'Content-Type' => 'application/json', 'X-Status' => 'ok' }
    @app = Rack::Builder.new {
      use Committee::Middleware::ResponseValidation, schema: schema
      run ->(_) { [200, response_headers, []] }
    }

    head '/characters'
    assert_equal 200, last_response.status

    response_headers['X-Status'] = 'invalid'
    head '/characters'
    assert_equal 500, last_response.status
  end

  it "optionally validates non-2xx invalid responses with invalid json" do
    @app = new_response_rack("{_}", {}, schema: open_api_3_schema, validate_success_only: false)
    get "/characters"
    assert_equal 500, last_response.status
    assert_match(/valid JSON/i, last_response.body)
  end

  describe "remote schema $ref" do
    it "passes through a valid response" do
      @app = new_response_rack(JSON.generate({ "sample" => "value" }), {}, schema: open_api_3_schema)
      get "/ref-sample"
      assert_equal 200, last_response.status
    end

    it "detects a invalid response" do
      @app = new_response_rack("{}", {}, schema: open_api_3_schema)
      get "/ref-sample"
      assert_equal 500, last_response.status
    end
  end

  describe 'check header' do
    [
      { check_header: true, description: 'valid value', header: { 'integer' => 1 }, expected: { status: 200 } },
      { check_header: true, description: 'missing value', header: { 'integer' => nil }, expected: { error: 'headers/integer/schema does not allow null values' } },
      { check_header: true, description: 'invalid value', header: { 'integer' => 'x' }, expected: { error: 'headers/integer/schema expected integer, but received String: "x"' } },

      { check_header: false, description: 'valid value', header: { 'integer' => 1 }, expected: { status: 200 } },
      { check_header: false, description: 'missing value', header: { 'integer' => nil }, expected: { status: 200 } },
      { check_header: false, description: 'invalid value', header: { 'integer' => 'x' }, expected: { status: 200 } },
    ].each do |h|
      check_header = h[:check_header]
      description = h[:description]
      header = h[:header]
      expected = h[:expected]
      describe "when #{check_header}" do
        %w(get post put patch delete options).each do |method|
          describe method do
            describe description do
              if expected[:error].nil?
                it 'should pass' do
                  @app = new_response_rack({}.to_json, header, schema: open_api_3_schema, raise: true, check_header: check_header)

                  send(method, "/header")
                  assert_equal expected[:status], last_response.status
                end
              else
                it 'should fail' do
                  @app = new_response_rack({}.to_json, header, schema: open_api_3_schema, raise: true, check_header: check_header)

                  error = assert_raises(Committee::InvalidResponse) do
                    get "/header"
                  end
                  assert_match(expected[:error], error.message)
                end
              end
            end
          end
        end
      end
    end
  end

  describe 'validate error option' do
    it "detects an invalid response status code" do
      @app = new_response_rack({ integer: '1' }.to_json, {}, app_status: 400, schema: open_api_3_schema, raise: true, validate_success_only: false)

      e = assert_raises(Committee::InvalidResponse) do
        get "/characters"
      end

      assert_match(/but received String: \"1\"/i, e.message)
    end

    it "detects an invalid response status code with validate_success_only=true" do
      @app = new_response_rack({ string_1: :honoka }.to_json, {}, app_status: 400, schema: open_api_3_schema, raise: true, validate_success_only: true)

      get "/characters"

      assert_equal 400, last_response.status
    end
  end

  describe ':accept_request_filter' do
    [
      { description: 'when not specified, includes everything', accept_request_filter: nil, expected: { status: 500 } },
      { description: 'when predicate matches, performs validation', accept_request_filter: ->(request) { request.path.start_with?('/v1/c') }, expected: { status: 500 } },
      { description: 'when predicate does not match, skips validation', accept_request_filter: ->(request) { request.path.start_with?('/v1/x') }, expected: { status: 200 } },
    ].each do |h|
      description = h[:description]
      accept_request_filter = h[:accept_request_filter]
      expected = h[:expected]

      it description do
        @app = new_response_rack('not_json', {}, schema: open_api_3_schema, prefix: '/v1', accept_request_filter: accept_request_filter)

        get 'v1/characters'

        assert_equal expected[:status], last_response.status
      end
    end
  end

  describe 'response type validation' do
    it "detects string value for number field when coerce_response_values is false" do
      @app = new_response_rack({ integer: '726' }.to_json, {}, app_status: 400, schema: open_api_3_schema, raise: true, validate_success_only: false, coerce_response_values: false)

      e = assert_raises(Committee::InvalidResponse) do
        get "/characters"
      end

      assert_match(/expected integer, but received String/i, e.message)
    end

    it "passes string value for number field when coerce_response_values is true" do
      @app = new_response_rack({ integer: '726' }.to_json, {}, app_status: 400, schema: open_api_3_schema, raise: true, validate_success_only: false, coerce_response_values: true)

      get "/characters"

      assert_equal 400, last_response.status
    end

    it "detects string value for number field by default (coerce_response_values defaults to false)" do
      @app = new_response_rack({ integer: '726' }.to_json, {}, app_status: 400, schema: open_api_3_schema, raise: true, validate_success_only: false)

      e = assert_raises(Committee::InvalidResponse) do
        get "/characters"
      end

      assert_match(/expected integer, but received String/i, e.message)
    end
  end

  it 'does not suppress application error' do
    @app = Rack::Builder.new {
      use Committee::Middleware::ResponseValidation, { schema: open_api_3_schema, raise: true }
      run lambda { |_|
        JSON.load('-') # invalid json
      }
    }

    assert_raises(JSON::ParserError) do
      get "/error", nil
    end
  end

  it "strict and invalid status" do
    @app = new_response_rack(JSON.generate(CHARACTERS_RESPONSE), {}, { schema: open_api_3_schema, strict: true }, { status: 201 })
    get "/characters"
    assert_equal 500, last_response.status
  end

  it "strict and invalid status with raise" do
    @app = new_response_rack(JSON.generate(CHARACTERS_RESPONSE), {}, { schema: open_api_3_schema, strict: true, raise: true }, { status: 201 })

    assert_raises(Committee::InvalidResponse) do
      get "/characters"
    end
  end

  it "strict and invalid content type" do
    @app = new_response_rack("abc", {}, { schema: open_api_3_schema, strict: true }, { content_type: 'application/text' })
    get "/characters"
    assert_equal 500, last_response.status
  end

  it "strict and invalid content type with raise" do
    @app = new_response_rack("abc", {}, { schema: open_api_3_schema, strict: true, raise: true }, { content_type: 'application/text' })

    assert_raises(Committee::InvalidResponse) do
      get "/characters"
    end
  end

  describe "native_response_validation option" do
    before do
      begin
        require "jsonschema_rs"
      rescue LoadError
        skip "jsonschema_rs is not installed"
      end
    end

    it "returns a valid response without parsing it" do
      body = JSON.generate(CHARACTERS_RESPONSE)
      @app = new_response_rack(body, {}, schema: open_api_3_schema, raise: true, native_response_validation: true)

      JSON.stub(:parse, ->(*) { flunk "parsed the body" }) { get "/characters" }
      assert_equal 200, last_response.status
      assert_equal body, last_response.body
    end

    it "gives the usual error for an invalid response" do
      errors = [false, true].map do |native|
        @app = new_response_rack('{"array_1":[1]}', {}, schema: open_api_3_schema, raise: true, native_response_validation: native)
        assert_raises(Committee::InvalidResponse) { get "/characters" }
      end

      assert_equal errors[0].message, errors[1].message
    end

    it "still validates response headers" do
      options = { schema: open_api_3_schema, raise: true, native_response_validation: true }
      @app = new_response_rack({}.to_json, { "integer" => "x" }, options)
      assert_raises(Committee::InvalidResponse) { get "/header" }
    end
  end

  describe "strict_response_content_type option" do
    it "passes through with undeclared content type when strict_response_content_type: false (default)" do
      @app = new_response_rack(JSON.generate(CHARACTERS_RESPONSE), { "Content-Type" => "application/vnd.api+json" }, schema: open_api_3_schema)
      get "/characters"
      assert_equal 200, last_response.status
    end

    it "raises with undeclared content type when strict_response_content_type: true" do
      @app = new_response_rack(JSON.generate(CHARACTERS_RESPONSE), { "Content-Type" => "application/vnd.api+json" }, schema: open_api_3_schema, strict_response_content_type: true, raise: true)
      assert_raises(Committee::InvalidResponse) do
        get "/characters"
      end
    end

    it "returns 500 with undeclared content type when strict_response_content_type: true without raise" do
      @app = new_response_rack(JSON.generate(CHARACTERS_RESPONSE), { "Content-Type" => "application/vnd.api+json" }, schema: open_api_3_schema, strict_response_content_type: true)
      get "/characters"
      assert_equal 500, last_response.status
    end

    it "passes through when response has no content schema with strict_response_content_type: true" do
      @app = new_response_rack("{}", { "Content-Type" => "application/vnd.api+json" }, schema: open_api_3_schema, strict_response_content_type: true)
      get "/no_content_schema"
      assert_equal 200, last_response.status
    end

    it "passes through with declared content type and strict_response_content_type: true" do
      @app = new_response_rack(JSON.generate(CHARACTERS_RESPONSE), { "Content-Type" => "application/json" }, schema: open_api_3_schema, strict_response_content_type: true)
      get "/characters"
      assert_equal 200, last_response.status
    end

    it "passes through with declared content type and charset param with strict_response_content_type: true" do
      @app = new_response_rack(JSON.generate(CHARACTERS_RESPONSE), { "Content-Type" => "application/json; charset=utf-8" }, schema: open_api_3_schema, strict_response_content_type: true)
      get "/characters"
      assert_equal 200, last_response.status
    end

    it "raises with undeclared content type matched via wildcard status code with strict_response_content_type: true" do
      @app = new_response_rack("{}", { "Content-Type" => "application/vnd.api+json" }, { schema: open_api_3_schema, strict_response_content_type: true, raise: true, validate_success_only: false }, { status: 400 })
      assert_raises(Committee::InvalidResponse) do
        get "/wildcard_response"
      end
    end

    it "raises with undeclared content type matched via default response with strict_response_content_type: true" do
      @app = new_response_rack("{}", { "Content-Type" => "application/vnd.api+json" }, { schema: open_api_3_schema, strict_response_content_type: true, raise: true, validate_success_only: false }, { status: 500 })
      assert_raises(Committee::InvalidResponse) do
        get "/default_response"
      end
    end

    it "calls error_handler with strict_response_content_type: true and raise: false" do
      called_err = nil
      pr = ->(e, _env) { called_err = e }
      @app = new_response_rack(JSON.generate(CHARACTERS_RESPONSE), { "Content-Type" => "application/vnd.api+json" }, schema: open_api_3_schema, strict_response_content_type: true, error_handler: pr)
      get "/characters"
      assert_equal 500, last_response.status
      assert_kind_of Committee::InvalidResponse, called_err
    end
  end

  describe "OpenAPI 3.1" do
    it "accepts a valid response" do
      @app = new_response_rack(JSON.generate(ValidItem), {}, schema: open_api_3_1_schema, raise: true)
      get "/items/1"
      assert_equal 200, last_response.status
    end

    it "rejects an invalid response" do
      @app = new_response_rack(JSON.generate(ValidItem.merge("name" => 1)), {}, schema: open_api_3_1_schema, raise: true)
      assert_raises(Committee::InvalidResponse) { get "/items/1" }
    end
  end

  describe "OpenAPI 3.2" do
    it "accepts a valid query response" do
      @app = new_response_rack(JSON.generate([{ "name" => "a" }]), {}, schema: open_api_3_2_schema, raise: true)
      custom_request("QUERY", "/items", {}, { input: JSON.generate("name" => "a"), "CONTENT_TYPE" => "application/json" })
      assert_equal 200, last_response.status
    end

    it "rejects an invalid query response" do
      @app = new_response_rack(JSON.generate([{ "name" => 1 }]), {}, schema: open_api_3_2_schema, raise: true)
      assert_raises(Committee::InvalidResponse) do
        custom_request("QUERY", "/items", {}, { input: JSON.generate("name" => "a"), "CONTENT_TYPE" => "application/json" })
      end
    end

    it "accepts a valid response body referenced from components.mediaTypes" do
      @app = new_response_rack(JSON.generate("name" => "a"), {}, schema: open_api_3_2_schema, raise: true)
      post "/shared"
      assert_equal 200, last_response.status
    end

    it "rejects an invalid response body referenced from components.mediaTypes" do
      @app = new_response_rack(JSON.generate("name" => 1), {}, schema: open_api_3_2_schema, raise: true)
      assert_raises(Committee::InvalidResponse) { post "/shared" }
    end

    # openapi_parser doesn't validate itemSchema yet
    it "skips a streaming response described by itemSchema" do
      @app = new_response_rack("data: {}\n\n", {}, { schema: open_api_3_2_schema, raise: true }, { content_type: "text/event-stream" })
      get "/events"
      assert_equal 200, last_response.status
    end
  end

  private

  def sequential_response_schema(content_type, version: '3.2.0', type: 'array')
    body_schema = { 'type' => type }
    body_schema.merge!('maxItems' => 2, 'items' => { 'type' => 'object', 'required' => ['a'] }) if type == 'array'
    document = { 'openapi' => version, 'info' => { 'title' => 'test', 'version' => '1.0.0' }, 'paths' => { '/records' => { 'get' => { 'responses' => { '200' => { 'description' => 'ok', 'content' => { content_type => { 'schema' => body_schema } } } } } } } }
    Committee::Drivers.load_from_data(document, nil, parser_options: { strict_reference_validation: true })
  end

  def new_response_rack(response, headers = {}, options = {}, rack_options = {})
    status = rack_options[:status] || 200
    content_type = rack_options[:content_type] || "application/json"
    headers = { "Content-Type" => content_type }.merge(headers)
    Rack::Builder.new {
      use Committee::Middleware::ResponseValidation, options
      run lambda { |_|
        [options.fetch(:app_status, status), headers, [response]]
      }
    }
  end
end
