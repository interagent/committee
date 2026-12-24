# frozen_string_literal: true

require "test_helper"

describe Committee::Utils do
  describe ".deep_copy" do
    it "enables string and symbol key access at every level" do
      copy = Committee::Utils.deep_copy({ "list" => [{ "id" => 1 }] })

      assert_equal 1, copy[:list][0][:id]
      assert_equal 1, copy["list"][0]["id"]
      assert_nil copy[:unknown]
    end

    it "shares no hash or array with the original" do
      original = { "list" => [{ "id" => 1 }] }
      copy = Committee::Utils.deep_copy(original)
      copy["list"][0]["id"] = 2
      copy["list"] << 3

      assert_equal({ "list" => [{ "id" => 1 }] }, original)
    end
  end

  describe ".schema_type" do
    def schema(type)
      Struct.new(:type).new(type)
    end

    it "returns a string type as is" do
      assert_equal "integer", Committee::Utils.schema_type(schema("integer"))
    end

    it "returns the first non-null type of an array-form type" do
      assert_equal "array", Committee::Utils.schema_type(schema(["null", "array"]))
      assert_equal "integer", Committee::Utils.schema_type(schema(["integer", "string"]))
    end

    it "returns nil when only null is listed" do
      assert_nil Committee::Utils.schema_type(schema(["null"]))
    end

    it "returns nil without a schema" do
      assert_nil Committee::Utils.schema_type(nil)
    end
  end
end
