# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "stringio"
require_relative "../lib/schema_splint/cli"
require_relative "../lib/schema_splint/conform"

class ReferenceTest < Minitest::Test
  def test_an_object_in_a_composition_can_supply_a_record
    item = { "type" => "object", "required" => ["count"], "properties" => { "count" => { "type" => "integer" } } }
    schemas = {
      "Choice" => { "oneOf" => [{ "type" => "string" }, item] },
      "Order" => { "allOf" => [{ "$ref" => "#/components/schemas/Choice/oneOf/1" }] }
    }
    spec = SchemaSplint::Spec.new("shop.json", { "components" => { "schemas" => schemas } })
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "shop.rbs"), SchemaSplint::Contract.new(spec, "Shop").to_rbs)
      check = SchemaSplint::Conform.new(dir)
      assert_empty check.problems({ "count" => 3 }, "Shop::order")
      assert_equal ["$.count"], check.problems({ "count" => "three" }, "Shop::order").map(&:path)
      assert_equal ["$.count"], check.problems({}, "Shop::order").map(&:path)
    end
  end

  def test_a_nested_reference_cannot_pick_up_a_schema_named_like_its_last_segment
    schemas = {
      "Parts" => { "oneOf" => [{ "type" => "integer" }, { "type" => "string" }] },
      "0" => { "type" => "boolean" },
      "Choice" => { "$ref" => "#/components/schemas/Parts/oneOf/0" },
      "Other" => { "$ref" => "#/components/schemas/Parts/oneOf/1" }
    }
    spec = SchemaSplint::Spec.new("shop.json", { "components" => { "schemas" => schemas } })
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "shop.rbs"), SchemaSplint::Contract.new(spec, "Shop").to_rbs)
      check = SchemaSplint::Conform.new(dir)
      assert_empty check.problems(42, "Shop::choice")
      refute_empty check.problems(false, "Shop::choice")
      assert_empty check.problems("water", "Shop::other")
      assert_empty check.problems(false, "Shop::t_0")
    end
  end

  def test_recursive_inline_references_are_refused_but_named_recursion_keeps_its_alias
    ref = "#/components/schemas/List/items"
    list = { "type" => "array", "items" => { "type" => "array", "items" => { "$ref" => ref } } }
    spec = SchemaSplint::Spec.new("shop.json", { "components" => { "schemas" => { "List" => list } } })
    writer = SchemaSplint::Contract.new(spec, "Shop")
    error = assert_raises(SchemaSplint::Error) { writer.to_rbs }
    assert_includes error.message, ref
    list["items"] = { "$ref" => "#/components/schemas/List" }
    assert_includes writer.to_rbs, "type list = Array[list]"
  end

  def test_bad_pointers_do_not_replace_the_last_contract
    Dir.mktmpdir do |dir|
      path = File.join(dir, "shop.json")
      dest = File.join(dir, "shop.rbs")
      File.write(dest, "module Shop\nend\n")
      args = ["rbs", "--spec", path, "--module", "Shop", "--out", dest]
      %w[01 -1 +0 1 - 99999999999999999999999 0/type 0/type/key 0/].each do |index|
        ref = "#/x-choices/#{index}"
        schema = { "allOf" => [{ "$ref" => ref }] }
        doc = { "openapi" => "3.1.0", "x-choices" => [{ "type" => "object" }], "components" => { "schemas" => { "Order" => schema } } }
        File.write(path, JSON.generate(doc))
        err = StringIO.new
        assert_equal 1, SchemaSplint::CLI.run(args, out: StringIO.new, err:)
        assert_includes err.string, ref
        assert_equal "module Shop\nend\n", File.read(dest)
      end
    end
  end
end
