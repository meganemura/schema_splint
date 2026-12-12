# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require_relative "../lib/schema_splint/cli"
require_relative "../lib/schema_splint/conform"

# One RBS file from the spec, checked from both sides: Steep holds the code to
# it, and Conform holds the data to it.
class ContractTest < Minitest::Test
  FIXTURE = File.expand_path("fixtures/shop", __dir__)

  def self.sig_dir
    @sig_dir ||= Dir.mktmpdir.tap do |dir|
      args = ["rbs", "--spec", File.join(FIXTURE, "openapi.yaml"), "--module", "Shop::Contract", "--out", File.join(dir, "shop.rbs")]
      raise "rbs failed" unless SchemaSplint::CLI.run(args, out: StringIO.new, err: $stderr).zero?
    end
  end

  def conform = @conform ||= SchemaSplint::Conform.new(ContractTest.sig_dir)

  def order
    {
      "id" => "ord_1", "status" => "paid", "placedAt" => "2026-12-01T00:00:00Z", "shippedAt" => nil,
      "payment" => { "id" => "pay_1", "brand" => "visa", "amount" => 1200, "currency" => "jpy" },
      "lines" => [{ "id" => "i1", "quantity" => 3, "sku" => "TSHIRT-M" }],
      "discountRate" => 1, "somethingNew" => { "the spec" => "does not know it yet" }
    }
  end

  def test_data_that_keeps_the_contract_passes_and_unknown_keys_are_ignored
    assert_empty conform.problems(order, "Shop::Contract::order")
    assert_empty conform.problems(JSON.parse(JSON.generate(order), symbolize_names: true), "Shop::Contract::get_order_200")
  end

  def test_a_hash_with_indifferent_access_is_read_too
    require "active_support"
    require "active_support/core_ext/hash/indifferent_access"
    body = JSON.parse(JSON.generate(order)).with_indifferent_access
    assert_empty conform.problems(body, "Shop::Contract::order")
    body[:payment][:amount] = "1200"
    assert_equal ["$.payment.amount expected Integer, got \"1200\""], conform.problems(body, "Shop::Contract::order").map(&:to_s)
  end

  def test_every_break_is_reported_with_its_path
    data = order
    data["payment"]["amount"] = "1200"
    data["status"] = "lost"
    data["lines"][0].delete("sku")
    data["id"] = nil
    assert_equal [
      '$.id expected String, got nil',
      '$.status expected "pending" | "paid" | "shipped" | "canceled", got "lost"',
      '$.payment.amount expected Integer, got "1200"',
      '$.lines[0].sku expected String, got nothing (the key is missing)'
    ].sort, conform.problems(data, "Shop::Contract::order").map(&:to_s).sort
  end

  def test_null_is_a_value_and_a_required_null_field_must_still_be_present
    type = "Shop::Contract::unpaid_order"
    unpaid = { "payment" => nil, "paidAt" => nil, "receipt" => nil }
    assert_empty conform.problems(unpaid, type)
    assert_empty conform.problems(unpaid.merge("reference" => "manual", "refund" => nil), type)
    assert_equal ["$.payment expected nil, got nothing (the key is missing)"],
                 conform.problems(unpaid.except("payment"), type).map(&:to_s)
    invalid = { "payment" => false, "paidAt" => "", "receipt" => {}, "refund" => 0, "reference" => 1 }
    assert_equal %w[$.paidAt $.payment $.receipt $.reference $.refund],
                 conform.problems(invalid, type).map(&:path).sort
  end

  def test_inline_map_interfaces_keep_value_types_and_avoid_schema_names
    spec = SchemaSplint::Spec.load(File.join(FIXTURE, "openapi.yaml"))
    writer = SchemaSplint::Contract.new(spec, "Shop::Contract")
    text = writer.to_rbs
    assert_equal text, writer.to_rbs
    assert_equal 1, text.scan(/interface _StringMap1$/).size
    assert_equal 1, text.scan(/def \[\]: \(String\) -> Integer\?$/).size
    type = "Shop::Contract::_Catalog"
    catalog = Struct.new(:prices, :sales, :labels).new({ "sku" => 1 }, { "sku" => nil }, { "sku" => "bag" })
    assert_empty conform.problems(catalog, type)
    catalog["prices"]["sku"] = "free"
    problems = conform.problems(catalog, type)
    assert_includes problems.map(&:path), '$["prices"].sku'
  end

  def test_metadata_interface_checks_the_available_entries
    type = "Shop::Contract::_Metadata"
    assert_empty conform.problems({ "size" => "M", gift: "yes" }, type)
    assert_equal ['$.size expected String, got 42 (Integer)'], conform.problems({ "size" => 42 }, type).map(&:to_s)
    assert_equal ['$["42"] expected key of type String, got 42 (Integer)'], conform.problems({ 42 => "M" }, type).map(&:to_s)
  end

  def test_metadata_checks_the_keys_as_well_as_the_values
    metadata = { "size" => "M", gift: "yes", 42 => false, "sku.a" => 1 }
    problems = conform.problems(order.merge("metadata" => metadata), "Shop::Contract::order")
    assert_equal [
      '$.metadata["42"] expected key of type String, got 42 (Integer)',
      '$.metadata["42"] expected String, got false (FalseClass)',
      '$.metadata["sku.a"] expected String, got 1 (Integer)'
    ], problems.map(&:to_s)
  end

  def test_record_paths_distinguish_one_key_from_two_nested_keys
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "names.rbs"), <<~RBS)
        type names = { "ship.to" => String, "ship" => { "to" => String } }
        type by_id = Hash[Integer, String]
      RBS
      contract = SchemaSplint::Conform.new(dir)
      problems = contract.problems({ "ship.to" => nil, "ship" => {} }, "names")
      assert_equal ['$["ship.to"]', "$.ship.to"], problems.map(&:path)
      assert_empty contract.problems({ 1 => "one" }, "by_id")
      assert_equal ['$.a expected key of type Integer, got "a"'], contract.problems({ "a" => "one" }, "by_id").map(&:to_s)
    end
  end

  def test_check_raises_with_every_problem
    error = assert_raises(SchemaSplint::Conform::Broken) { conform.check!({ "id" => 1 }, "Shop::Contract::payment") }
    assert_match(/does not conform to Shop::Contract::payment/, error.message)
    assert_equal 4, error.problems.size
  end

  def test_the_command_checks_json_files
    Dir.mktmpdir do |dir|
      good = File.join(dir, "good.json")
      bad = File.join(dir, "bad.json")
      File.write(good, JSON.generate(order))
      File.write(bad, JSON.generate(order.merge("status" => "lost")))
      out = StringIO.new
      args = ["conform", "--sig", ContractTest.sig_dir, "--type", "Shop::Contract::order", good, bad]
      assert_equal 1, SchemaSplint::CLI.run(args, out:, err: $stderr)
      assert_equal "#{bad}: $.status expected \"pending\" | \"paid\" | \"shipped\" | \"canceled\", got \"lost\"\n", out.string
    end
  end

  def test_an_enum_without_an_exact_rbs_literal_leaves_the_previous_contract_intact
    Dir.mktmpdir do |dir|
      path = File.join(dir, "shop.json")
      dest = File.join(dir, "shop.rbs")
      args = ["rbs", "--spec", path, "--module", "Shop", "--out", dest]
      File.write(dest, "module Shop\nend\n")
      [[], [1, 1.5], [[1]], [{ "amount" => 1 }]].each do |values|
        File.write(path, JSON.generate(openapi: "3.1.0", components: { schemas: { Discount: { enum: values } } }))
        err = StringIO.new
        assert_equal 1, SchemaSplint::CLI.run(args.dup, out: StringIO.new, err:)
        assert_includes err.string, "enum"
        assert_includes err.string, values.empty? ? "empty" : values.last.inspect
        assert_equal "module Shop\nend\n", File.read(dest)
      end
    end
  end

  def test_the_rbs_check_fails_when_the_spec_moved
    Dir.mktmpdir do |dir|
      spec = File.join(dir, "openapi.yaml")
      FileUtils.cp(File.join(FIXTURE, "openapi.yaml"), spec)
      args = ["rbs", "--spec", spec, "--module", "B", "--out", File.join(dir, "b.rbs")]
      quiet = { out: StringIO.new, err: StringIO.new }
      assert_equal 0, SchemaSplint::CLI.run(args, **quiet)
      assert_equal 0, SchemaSplint::CLI.run(args + ["--check"], **quiet)
      File.write(spec, File.read(spec).sub("amount: { type: integer }", "amount: { type: string }"))
      assert_equal 1, SchemaSplint::CLI.run(args + ["--check"], **quiet)
    end
  end

  def test_an_operation_the_spec_does_not_have_is_refused
    spec = SchemaSplint::Spec.load(File.join(FIXTURE, "openapi.yaml"))
    error = assert_raises(SchemaSplint::Error) { spec.operation("noSuchOperation") }
    assert_equal "#{spec.path}: no operation noSuchOperation", error.message
  end

  def test_steep_holds_the_code_to_the_same_rbs
    skip "steep is not installed" unless system("steep --version", out: File::NULL, err: File::NULL)
    Dir.mktmpdir do |dir|
      FileUtils.cp_r(ContractTest.sig_dir, File.join(dir, "sig"))
      File.write(File.join(dir, "sig", "client.rbs"), <<~RBS)
        module Shop
          def self.unpaid: () -> Contract::unpaid_order
          def self.order: (String id) -> Contract::get_order_200
        end
      RBS
      File.write(File.join(dir, "client.rb"), <<~RUBY)
        module Shop
          def self.unpaid = JSON.parse("{}")
          def self.order(id) = JSON.parse("{}")
        end
      RUBY
      File.write(File.join(dir, "app.rb"), <<~RUBY)
        order = Shop.order("ord_1")
        order["payment"]["amount"] + 1
        order["lines"].sum { _1["quantity"] }
        order["shippedAt"].then { _1 ? Time.iso8601(_1) : nil }
        order["deliveryDate"].upcase
        order["payment"]["amount"].upcase
        Shop.unpaid["payment"].upcase
      RUBY
      File.write(File.join(dir, "Steepfile"), %(target :app do\n  check "client.rb", "app.rb"\n  signature "sig"\n  library "json", "time"\nend\n))
      out, = Open3.capture2e({ "LANG" => "C.UTF-8" }, "steep", "check", chdir: dir)
      out = out.force_encoding("UTF-8")
      errors = out.scan(/^app\.rb:(\d+):\d+: \[error\] (.*)$/)
      assert_equal [["5", "Type `(::String | nil)` does not have method `upcase`"], ["6", "Type `::Integer` does not have method `upcase`"],
                    ["7", "Type `nil` does not have method `upcase`"]], errors, out
    end
  end
end
