# frozen_string_literal: true

require "test_helper"

begin
  require "jsonschema_rs"
rescue LoadError
  # The gem is optional, and has no release for every Ruby.
end

describe Committee::SchemaValidator::OpenAPI3::NativeResponseValidator do
  before do
    skip "jsonschema_rs is not installed" unless defined?(JSONSchema)
  end

  def media_type(schema, version: "3.0.3", components: {})
    content = { "application/json" => { "schema" => schema } }
    responses = { "200" => { "description" => "ok", "content" => content } }
    document = { "openapi" => version, "info" => { "title" => "t", "version" => "1" }, "paths" => { "/" => { "get" => { "responses" => responses } } }, "components" => { "schemas" => components } }
    open_api = OpenAPIParser.parse(document, strict_reference_validation: true)
    open_api.paths.path["/"].get.responses.response["200"].content["application/json"]
  end

  def valid?(schema, body, **options)
    Committee::SchemaValidator::OpenAPI3::NativeResponseValidator.new.valid?(media_type(schema, **options), body)
  end

  def property(schema)
    { "type" => "object", "properties" => { "a" => schema } }
  end

  it "accepts a valid body" do
    schema = { "type" => "object", "required" => ["id"], "additionalProperties" => false, "properties" => { "id" => { "type" => "integer" }, "at" => { "type" => "string", "format" => "date-time" }, "on" => { "type" => "string", "format" => "date" }, "note" => { "type" => "string", "nullable" => true } } }

    assert valid?(schema, '{"id":1,"at":"2026-01-31T10:00:00+09:00","on":"2028-02-29","note":null}')
  end

  it "accepts a body for a schema that contains itself" do
    node = { "type" => "object", "properties" => { "id" => { "type" => "integer" }, "next" => { "$ref" => "#/components/schemas/Node" } } }
    reference = { "$ref" => "#/components/schemas/Node" }

    assert valid?(reference, '{"id":1,"next":{"id":2}}', components: { "Node" => node })
    refute valid?(reference, '{"id":1,"next":{"id":"2"}}', components: { "Node" => node })
  end

  it "accepts null for a nullable enum" do
    assert valid?(property({ "type" => "string", "enum" => ["x"], "nullable" => true }), '{"a":null}')
    refute valid?(property({ "type" => "string", "enum" => ["x"] }), '{"a":null}')
  end

  it "leaves null next to allOf to openapi_parser" do
    refute valid?(property({ "nullable" => true, "allOf" => [{ "type" => "object" }] }), '{"a":null}')
  end

  { "date" => "2026-02-30", "date-time" => "2026-13-01T00:00:00Z", "email" => "a", "uuid" => "1" }.each do |format, value|
    it "rejects an invalid #{format}" do
      refute valid?(property({ "type" => "string", "format" => format }), JSON.generate("a" => value))
    end
  end

  it "ignores a format that openapi_parser does not check" do
    assert valid?(property({ "type" => "string", "format" => "ipv4" }), '{"a":"x"}')
  end

  it "rejects text that is not one JSON document" do
    ["", '{"a":1', "{} {}", "NaN"].each { |body| refute valid?({}, body), body }
  end

  # Draft 4 does not know some of these keywords and would accept every value.
  { "const" => 1, "contains" => {}, "if" => {}, "prefixItems" => [{}], "propertyNames" => {}, "dependentRequired" => {}, "patternProperties" => {}, "oneOf" => [{}], "not" => { "type" => "string" }, "pattern" => "x", "multipleOf" => 1 }.each do |keyword, value|
    it "leaves a schema with #{keyword} to openapi_parser" do
      refute valid?(property({ keyword => value }), '{"a":1}')
    end
  end

  it "leaves an OpenAPI 3.1 document to openapi_parser" do
    assert valid?(property({ "type" => "string" }), '{"a":"x"}')
    refute valid?(property({ "type" => "string" }), '{"a":"x"}', version: "3.1.0")
  end

  it "leaves an invalid schema to openapi_parser" do
    refute valid?(property({ "type" => "string", "minLength" => "1" }), '{"a":"x"}')
  end
end
