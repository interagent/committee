# frozen_string_literal: true

require "test_helper"

describe Committee::RequestUnpacker do
  it "unpacks JSON on Content-Type: application/json" do
    env = { "CONTENT_TYPE" => "application/json", "rack.input" => StringIO.new('{"x":"y"}'), }
    request = Rack::Request.new(env)
    unpacker = Committee::RequestUnpacker.new
    assert_equal([{ "x" => "y" }, false], unpacker.unpack_request_params(request))
    assert_equal '{"x":"y"}', env["rack.input"].read
  end

  it "unpacks JSON on Content-Type: application/vnd.api+json" do
    env = { "CONTENT_TYPE" => "application/vnd.api+json", "rack.input" => StringIO.new('{"x":"y"}'), }
    request = Rack::Request.new(env)
    unpacker = Committee::RequestUnpacker.new
    assert_equal([{ "x" => "y" }, false], unpacker.unpack_request_params(request))
  end

  it "unpacks JSON on no Content-Type" do
    env = { "rack.input" => StringIO.new('{"x":"y"}'), }
    request = Rack::Request.new(env)
    unpacker = Committee::RequestUnpacker.new
    assert_equal([{ "x" => "y" }, false], unpacker.unpack_request_params(request))
  end

  it "doesn't unpack JSON on application/x-ndjson" do
    env = { "CONTENT_TYPE" => "application/x-ndjson", "rack.input" => StringIO.new('{"x":"y"}\n{"a":"b"}'), }
    request = Rack::Request.new(env)
    unpacker = Committee::RequestUnpacker.new
    assert_equal([{}, false], unpacker.unpack_request_params(request))
  end

  describe "JSON media type boundaries" do
    %w[application/json-seq application/problem+json-seq x-application/json].each do |content_type|
      it "does not unpack JSON on #{content_type}" do
        request = Rack::Request.new({ "CONTENT_TYPE" => content_type, "rack.input" => StringIO.new('{"x":"y"}') })

        assert_equal [{}, false], Committee::RequestUnpacker.new.unpack_request_params(request)
      end
    end
  end

  it "doesn't unpack JSON under other Content-Types" do
    %w[application/x-www-form-urlencoded multipart/form-data].each do |content_type|
      env = { "CONTENT_TYPE" => content_type, "rack.input" => StringIO.new('{"x":"y"}'), }
      request = Rack::Request.new(env)
      unpacker = Committee::RequestUnpacker.new
      assert_equal([{}, false], unpacker.unpack_request_params(request))
    end
  end

  it "unpacks JSON under other Content-Types with optimistic_json" do
    %w[application/x-www-form-urlencoded multipart/form-data].each do |content_type|
      env = { "CONTENT_TYPE" => content_type, "rack.input" => StringIO.new('{"x":"y"}'), }
      request = Rack::Request.new(env)
      unpacker = Committee::RequestUnpacker.new(optimistic_json: true)
      assert_equal([{ "x" => "y" }, false], unpacker.unpack_request_params(request))
    end
  end

  it "returns {} when unpacking non-JSON with optimistic_json" do
    %w[application/x-www-form-urlencoded multipart/form-data].each do |content_type|
      env = { "CONTENT_TYPE" => content_type, "rack.input" => StringIO.new('x=y&foo=42'), }
      request = Rack::Request.new(env)
      unpacker = Committee::RequestUnpacker.new(optimistic_json: true)
      assert_equal([{}, false], unpacker.unpack_request_params(request))
    end
  end

  it "uses raw bodies only when optimistic JSON parsing fails" do
    [['hello', 'hello'], ['{"x":"y"}', { 'x' => 'y' }]].each do |body, expected|
      request = Rack::Request.new({ "CONTENT_TYPE" => "text/plain", "rack.input" => StringIO.new(body) })
      unpacker = Committee::RequestUnpacker.new(allow_raw_body: true, optimistic_json: true)

      assert_equal [expected, false], unpacker.unpack_request_params(request)
      assert_equal body, request.body.read
    end
  end

  it "does not treat JSON or disabled forms as raw bodies" do
    [['application/json', ''], ['application/x-www-form-urlencoded', 'x=y'], ['multipart/form-data', 'x=y']].each do |content_type, body|
      request = Rack::Request.new({ "CONTENT_TYPE" => content_type, "rack.input" => StringIO.new(body) })
      unpacker = Committee::RequestUnpacker.new(allow_raw_body: true)

      assert_equal [{}, false], unpacker.unpack_request_params(request)
    end
  end

  it "unpacks an empty hash on an empty request body" do
    env = { "CONTENT_TYPE" => "application/json", "rack.input" => StringIO.new(""), }
    request = Rack::Request.new(env)
    unpacker = Committee::RequestUnpacker.new
    assert_equal([{}, false], unpacker.unpack_request_params(request))
  end

  it "rewinds sequential JSON bodies before parsing errors" do
    body = "{\"a\":1}\n{\n"
    request = Rack::Request.new({ 'REQUEST_METHOD' => 'POST', 'CONTENT_TYPE' => 'application/jsonl', 'rack.input' => StringIO.new(body) })
    unpacker = Committee::RequestUnpacker.new(allow_sequential_json: true)

    assert_raises(JSON::ParserError) { unpacker.unpack_request_params(request) }
    assert_equal body, request.body.read
  end

  it "doesn't unpack form params" do
    %w[application/x-www-form-urlencoded multipart/form-data].each do |content_type|
      env = { "CONTENT_TYPE" => content_type, "rack.input" => StringIO.new("x=y"), }
      request = Rack::Request.new(env)
      unpacker = Committee::RequestUnpacker.new
      assert_equal([{}, false], unpacker.unpack_request_params(request))
    end
  end

  it "unpacks form params through Rack::Lint without a rewindable input" do
    app = Rack::Lint.new(lambda { |env|
      params, is_form_params = Committee::RequestUnpacker.new(allow_form_params: true).unpack_request_params(Rack::Request.new(env))
      assert_equal({ "x" => "y" }, params)
      assert is_form_params
      [200, {}, []]
    })
    env = Rack::MockRequest.env_for("/", method: "POST", input: "x=y", "CONTENT_TYPE" => "application/x-www-form-urlencoded")

    status, _headers, _body = app.call(env)

    assert_equal 200, status
  end

  it "unpacks form params with allow_form_params" do
    %w[application/x-www-form-urlencoded multipart/form-data].each do |content_type|
      env = { "CONTENT_TYPE" => content_type, "rack.input" => StringIO.new("x=y"), }
      request = Rack::Request.new(env)
      unpacker = Committee::RequestUnpacker.new(allow_form_params: true)
      assert_equal([{ "x" => "y" }, true], unpacker.unpack_request_params(request))
    end
  end

  it "unpacks form & query params with allow_form_params and allow_query_params" do
    %w[application/x-www-form-urlencoded multipart/form-data].each do |content_type|
      env = { "CONTENT_TYPE" => content_type, "rack.input" => StringIO.new("x=y"), "QUERY_STRING" => "a=b" }
      request = Rack::Request.new(env)
      unpacker = Committee::RequestUnpacker.new(allow_form_params: true, allow_query_params: true)
      assert_equal([{ "x" => "y" }, true], unpacker.unpack_request_params(request))
    end
  end

  it "unpacks query params with allow_query_params" do
    env = { "rack.input" => StringIO.new(""), "QUERY_STRING" => "a=b" }
    request = Rack::Request.new(env)
    unpacker = Committee::RequestUnpacker.new(allow_query_params: true)
    assert_equal({ "a" => "b" }, unpacker.unpack_query_params(request))
  end

  it "unpacks query params from non-get requests with allow_non_get_query_params" do
    env = { "rack.input" => StringIO.new(""), "REQUEST_METHOD" => "PUT", "QUERY_STRING" => "a=b" }
    request = Rack::Request.new(env)
    unpacker = Committee::RequestUnpacker.new({ allow_query_params: true, allow_non_get_query_params: true })
    assert_equal({ "a" => "b" }, unpacker.unpack_query_params(request))
  end

  it "errors if JSON is not an object" do
    env = { "CONTENT_TYPE" => "application/json", "rack.input" => StringIO.new('[2]'), }
    request = Rack::Request.new(env)
    assert_raises(Committee::BadRequest) do
      Committee::RequestUnpacker.new.unpack_request_params(request)
    end
  end

  it "errors on an unknown Content-Type" do
    env = { "CONTENT_TYPE" => "application/whats-this", "rack.input" => StringIO.new('{"x":"y"}'), }
    request = Rack::Request.new(env)
    unpacker = Committee::RequestUnpacker.new
    assert_equal([{}, false], unpacker.unpack_request_params(request))
  end

  # this is mostly here for line coverage
  it "unpacks JSON containing an array" do
    env = { "rack.input" => StringIO.new('{"x":[]}'), }
    request = Rack::Request.new(env)
    unpacker = Committee::RequestUnpacker.new
    assert_equal([{ "x" => [] }, false], unpacker.unpack_request_params(request))
  end

  it "unpacks http header" do
    env = { "HTTP_FOO_BAR" => "some header value", "rack.input" => StringIO.new(""), }
    request = Rack::Request.new(env)
    unpacker = Committee::RequestUnpacker.new({ allow_header_params: true })
    assert_equal({ "FOO-BAR" => "some header value" }, unpacker.unpack_headers(request))
  end

  it "includes request body when`use_get_body` is true" do
    env = { "rack.input" => StringIO.new('{"x":1, "y":2}'), "REQUEST_METHOD" => "GET", "QUERY_STRING" => "data=value&x=aaa", }
    request = Rack::Request.new(env)
    unpacker = Committee::RequestUnpacker.new({ allow_query_params: true, allow_get_body: true })
    assert_equal([{ 'x' => 1, 'y' => 2 }, false], unpacker.unpack_request_params(request))
  end

  it "doesn't include request body when `use_get_body` is false" do
    env = { "rack.input" => StringIO.new('{"x":1, "y":2}'), "REQUEST_METHOD" => "GET", "QUERY_STRING" => "data=value&x=aaa", }
    request = Rack::Request.new(env)
    unpacker = Committee::RequestUnpacker.new({ allow_query_params: true, use_get_body: false })
    assert_equal({ 'data' => 'value', 'x' => 'aaa' }, unpacker.unpack_query_params(request))
  end

  it "decodes path params as UTF-8 and keeps a plus sign" do
    params = { "name" => "Z%C3%BCrich+1".b, "tags" => ["a%2Fb", nil], "filter" => { "role" => "%40" } }

    assert_equal({ "name" => "Zürich+1", "tags" => ["a/b", nil], "filter" => { "role" => "@" } }, Committee::RequestUnpacker.unescape_path_params(params))
  end

  it "does not decode path params that are not valid UTF-8" do
    assert_equal "%FF%41", Committee::RequestUnpacker.unescape_path_params("%FF%41")
  end
end
