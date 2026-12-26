# frozen_string_literal: true

require "test_helper"

describe Committee::Drivers::OpenAPI3::Driver do
  before do
    @driver = Committee::Drivers::OpenAPI3::Driver.new
  end

  it "has a name" do
    assert_equal :open_api_3, @driver.name
  end

  it "has a schema class" do
    assert_equal Committee::Drivers::OpenAPI3::Schema, @driver.schema_class
  end

  it "override methods" do
    parser = OpenAPIParser.parse(open_api_3_data, strict_reference_validation: false)
    schema = @driver.parse(parser)

    assert_kind_of Committee::Drivers::OpenAPI3::Schema, schema
    assert_kind_of OpenAPIParser::Schemas::OpenAPI, schema.open_api
    assert_equal @driver, schema.driver
  end

  it "defaults to coercing form parameters" do
    assert_equal true, @driver.default_coerce_form_params
  end

  it "defaults to path parameters" do
    assert_equal true, @driver.default_path_params
  end

  it "defaults to query parameters" do
    assert_equal true, @driver.default_query_params
  end

  describe "Schema" do
    describe "#operation_object" do
      describe "path template" do
        it "gets a normal path" do
          obj = open_api_3_schema.operation_object("/path_template_test/no_template", "get")
          assert_equal "/path_template_test/no_template", obj.original_path
        end

        it "gets a template path" do
          obj = open_api_3_schema.operation_object("/path_template_test/test", "get")
          assert_equal "/path_template_test/{template_name}", obj.original_path
        end

        it "gets a nested template path" do
          obj = open_api_3_schema.operation_object("/path_template_test/abc/nested", "get")
          assert_equal "/path_template_test/{template_name}/nested", obj.original_path
          assert_equal({ "template_name" => "abc" }, obj.path_params)
        end

        it "gets a double nested template path" do
          obj = open_api_3_schema.operation_object("/path_template_test/test/nested/abc", "get")
          assert_equal "/path_template_test/{template_name}/nested/{nested_parameter}", obj.original_path
          assert_equal({ "template_name" => "test", "nested_parameter" => "abc" }, obj.path_params)
        end

        it "gets a twice nested template path" do
          obj = open_api_3_schema.operation_object("/path_template_test/test/abc", "get")
          assert_equal "/path_template_test/{template_name}/{nested_parameter}", obj.original_path
          assert_equal({ "template_name" => "test", "nested_parameter" => "abc" }, obj.path_params)
        end

        it "gets a twice nested concrete path" do
          obj = open_api_3_schema.operation_object("/path_template_test/test/abc/finish", "get")
          assert_equal "/path_template_test/{template_name}/{nested_parameter}/finish", obj.original_path
          assert_equal({ "template_name" => "test", "nested_parameter" => "abc" }, obj.path_params)
        end

        it "gets an ambiguous path" do
          obj = open_api_3_schema.operation_object("/ambiguous/no_template", "get")
          assert_equal "/{ambiguous}/no_template", obj.original_path
          assert_equal({ "ambiguous" => "ambiguous" }, obj.path_params)
        end

        it "gets a path with a partly templated segment" do
          get = { "get" => { "responses" => { "200" => { "description" => "ok" } } } }
          schema = Committee::Drivers.load_from_data({ "openapi" => "3.0.3", "info" => { "title" => "t", "version" => "1" }, "paths" => { "/files/{name}.json" => get } }, parser_options: { strict_reference_validation: true })

          obj = schema.operation_object("/files/report.json", "get")
          assert_equal "/files/{name}.json", obj.original_path
          assert_equal({ "name" => "report" }, obj.path_params)
        end

        it "prefers the first path of the document when paths match equally well" do
          get = { "get" => { "responses" => { "200" => { "description" => "ok" } } } }
          [["/{a}/x", "/y/{b}"], ["/y/{b}", "/{a}/x"]].each do |paths|
            schema = Committee::Drivers.load_from_data({ "openapi" => "3.0.3", "info" => { "title" => "t", "version" => "1" }, "paths" => paths.to_h { |path| [path, get] } }, parser_options: { strict_reference_validation: true })

            assert_equal paths.first, schema.operation_object("/y/x", "get").original_path
          end
        end

        it "finds nothing in a document without paths" do
          schema = Committee::Drivers.load_from_data({ "openapi" => "3.1.0", "info" => { "title" => "t", "version" => "1" }, "webhooks" => {} }, parser_options: { strict_reference_validation: true })

          assert_nil schema.operation_object("/", "get")
        end
      end
    end
  end
end
