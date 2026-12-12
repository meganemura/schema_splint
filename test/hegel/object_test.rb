# frozen_string_literal: true

require "minitest/autorun"
require "hegel"
require_relative "../contract_test"
require_relative "../support/api_object"

# A body checked as a plain hash against the record, and the same body
# wrapped in the model and checked against the interface through its readers
# and through its brackets, must break in the same places. The record names
# the wire's keys and the readers are snake_case, and an object reads a
# missing key as nil, so the three are compared after those two
# translations and nothing else.
class ObjectPropertyTest < Minitest::Test
  include Hegel::Syntax::Methods

  SETTINGS = { test_cases: 200, seed: 11, suppress_health_check: %i[too_slow filter_too_much] }.freeze

  MISSING = "nothing (the key is missing)"

  # The keys a body may leave out. The record holds a present one to its
  # type, while a reader of one is `T?`, because an object answers nil for
  # it either way.
  OPTIONAL = %w[deliveryDate giftWrap discountRate kind unitPrice].freeze

  def conform = @conform ||= SchemaSplint::Conform.new(ContractTest.sig_dir)

  # Any leaf value, right or wrong for its field.
  def leaf
    one_of(
      text(max_size: 3),
      integers(min_value: -3, max_value: 3),
      floats(allow_nan: false, allow_infinity: false),
      booleans,
      just(nil),
      sampled_from(%w[pending paid shipped canceled])
    )
  end

  # A hash with each key present or absent, and each present key holding a
  # leaf or what `nested` draws for it.
  def body(tc, keys, nested = {})
    keys.each_with_object({}) do |key, hash|
      next unless tc.draw(booleans(p: 0.8))

      hash[key] = nested.key?(key) ? nested[key].call : tc.draw(leaf)
    end
  end

  def draw_order(tc)
    payment = -> { body(tc, %w[id brand amount currency kind]) }
    lines = -> { Array.new(tc.draw(integers(min_value: 0, max_value: 2))) { body(tc, %w[id quantity sku unitPrice]) } }
    body(tc, %w[id status placedAt shippedAt deliveryDate giftWrap discountRate payment lines], { "payment" => payment, "lines" => lines })
  end

  # A problem as text, with the path in the record's terms: wire keys, and
  # `.key` for `["key"]`. An alias such as `line_item` and an interface such
  # as `_LineItem` name the same schema.
  def said(path, problem)
    "#{path} expected #{problem.expected.delete("_").downcase}, got #{problem.actual}"
  end

  def test_null_only_fields_accept_no_other_leaf_in_the_record_or_the_model
    Hegel.test(**SETTINGS) do |tc|
      key = tc.draw(sampled_from(%w[payment paidAt receipt refund]))
      value = tc.draw(leaf)
      data = { "payment" => nil, "paidAt" => nil, "receipt" => nil }.merge(key => value)
      assert_equal value.nil?, conform.problems(data, "Shop::Contract::unpaid_order").empty?
      assert_equal value.nil?, conform.problems(WrappingApiObject.new(data), "Shop::Contract::_UnpaidOrder").empty?
    end
  end

  def test_literal_keys_and_enum_values_survive_the_rbs_parser
    Hegel.test(**SETTINGS) do |tc|
      prefix = tc.draw(text(alphabet: "ab.\n\"\\/[0]雪", max_size: 12))
      key = prefix + tc.draw(sampled_from(['#{id}', '#@label', '#$ref']))
      schema = { "type" => "object", "required" => [key], "properties" => { key => { "enum" => [key] } } }
      spec = SchemaSplint::Spec.new("shop.json", { "components" => { "schemas" => { "Label" => schema } } })
      rbs = SchemaSplint::Contract.new(spec, "Shop").to_rbs
      record, interface = RBS::Parser.parse_signature(rbs).last.first.members
      assert_equal key, record.type.fields.fetch(key).literal
      bracket = interface.members.find { _1.name == :[] }.overloads.first.method_type.type
      assert_equal [key, key.to_sym], bracket.required_positionals.first.type.types.map(&:literal)
      assert_equal key, bracket.return_type.literal
    end
  end

  def test_local_pointers_distinguish_array_indexes_from_keys
    Hegel.test(**SETTINGS) do |tc|
      index = tc.draw(integers(min_value: 0, max_value: 12))
      key = tc.draw(sampled_from(["", "0", "01", "/", "~", "a~/b", "~1", "~0", "値"]))
      token = key.gsub("~", "~0").gsub("/", "~1")
      choices = Array.new(13) { |i| { key => { "position" => i } } }
      spec = SchemaSplint::Spec.new("shop.json", { "x-choices" => choices })
      assert_equal({ "position" => index }, spec.deref({ "$ref" => "#/x-choices/#{index}/#{token}" }))
    end
  end

  def test_inline_and_named_string_maps_agree_on_the_same_model_values
    catalog = Struct.new(:prices, :sales, :labels)
    Hegel.test(**SETTINGS) do |tc|
      key = tc.draw(text(max_size: 8))
      map = { key => tc.draw(leaf) }
      model = catalog.new(nil, nil, map)
      named = conform.problems(map, "Shop::Contract::_Metadata")
      inline = conform.problems(model, "Shop::Contract::_Catalog")
      assert_equal named.map(&:expected), inline.map(&:expected)
      assert_equal named.map(&:actual), inline.map(&:actual)
    end
  end

  def test_map_lookup_allows_nil_but_a_present_wire_value_still_has_its_declared_type
    Hegel.test(**SETTINGS) do |tc|
      key = tc.draw(text(max_size: 10))
      value = tc.draw(leaf)
      map = { key => value }
      assert_equal value.is_a?(String), conform.problems(map, "Shop::Contract::metadata").empty?
      assert_equal value.nil? || value.is_a?(String), conform.problems(map, "Shop::Contract::_Metadata").empty?
    end
  end

  def test_metadata_paths_round_trip_punctuation_and_non_ascii_names
    Hegel.test(**SETTINGS) do |tc|
      name = tc.draw(text(alphabet: "ab.\n\"\\/[0]雪", min_size: 0, max_size: 15))
      problems = conform.problems({ name => 123 }, "Hash[String, String]")
      assert_equal 1, problems.size
      suffix = problems.first.path.delete_prefix("$")
      key = suffix.start_with?(".") ? suffix.delete_prefix(".") : JSON.parse(suffix).fetch(0)
      assert_equal name, key
      assert_match(/\A\.[a-z][a-z0-9]*\z/, suffix) if suffix.start_with?(".")
    end
  end

  def test_a_hash_and_the_model_around_it_break_in_the_same_places
    Hegel.test(**SETTINGS) do |tc|
      data = draw_order(tc)
      # An object reads a missing key as nil: a missing required key is nil
      # to the readers, and an optional key that holds nil is allowed.
      expected = conform.problems(data, "Shop::Contract::order").filter_map do |problem|
        next if problem.actual == "nil" && OPTIONAL.include?(problem.path[/\w+\z/])
        next said(problem.path, problem) unless problem.actual == MISSING
        next if problem.expected.end_with?("?")

        said(problem.path, problem.with(actual: "nil"))
      end
      found = conform.problems(WrappingApiObject.new(data), "Shop::Contract::_Order")
      readers, brackets = found.partition { _1.path.start_with?("$.") }
      assert_equal expected.sort, readers.map { said(_1.path.gsub(/_([a-z])/) { $1.upcase }, _1) }.sort, data.inspect
      assert_equal expected.sort, brackets.map { said(_1.path.gsub(/\["(\w+)"\]/) { ".#{$1}" }, _1) }.sort, data.inspect
    end
  end
end
