# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "active_support"
require "active_support/core_ext/hash/indifferent_access"
require_relative "contract_test"

# Conform holds an object to an interface by calling what the interface
# declares, so the model's own name mapping and wrapping run. The model is
# the one the overlay test leaves unchanged, with one plain def added.
class ObjectTest < Minitest::Test
  class ApiObject
    def initialize(hash) = @hash = hash.with_indifferent_access
    def id = @hash[:id]
    def [](key) = wrap(@hash[key])
    def method_missing(name, *) = wrap(@hash[name.to_s.gsub(/_([a-z])/) { $1.upcase }])
    def respond_to_missing?(*) = true

    private

    def wrap(value) = value.is_a?(Hash) ? ApiObject.new(value) : value
  end

  # The same model, with arrays of objects wrapped too.
  class WrappingApiObject < ApiObject
    private

    def wrap(value)
      case value
      when Hash then WrappingApiObject.new(value)
      when Array then value.map { wrap(_1) }
      else value
      end
    end
  end

  def conform = @conform ||= SchemaSplint::Conform.new(ContractTest.sig_dir)

  def order
    {
      "id" => "ord_1", "status" => "paid", "placedAt" => "2026-12-01T00:00:00Z", "shippedAt" => nil,
      "payment" => { "id" => "pay_1", "brand" => "visa", "amount" => 1200, "currency" => "jpy" },
      "lines" => [{ "id" => "i1", "quantity" => 3, "sku" => "TSHIRT-M" }]
    }
  end

  def test_an_object_that_answers_every_reader_and_key_passes
    assert_empty conform.problems(WrappingApiObject.new(order), "Shop::Contract::_Order")
  end

  # Steep passes `order["lines"].sum(&:quantity)`, because the RBS line says
  # the client returns `_Order`. Calling it shows the items stay plain
  # hashes, which answer `[]` and no reader.
  def test_a_nested_value_the_model_does_not_wrap_is_reported_where_it_breaks
    problems = conform.problems(ApiObject.new(order), "Shop::Contract::_Order").map(&:to_s)
    assert_equal %w[id quantity sku unit_price].map { "$.lines[0].#{_1} expected an answer, got NoMethodError: undefined method `#{_1}' for an instance of ActiveSupport::HashWithIndifferentAccess" },
                 problems.map { _1.sub(/'(\w+)'/, "`\\1'") }
  end

  def test_a_wrong_value_is_reported_through_the_readers_and_the_brackets
    data = order
    data["payment"]["amount"] = "1200"
    data["status"] = "lost"
    assert_equal [
      '$.status expected "pending" | "paid" | "shipped" | "canceled", got "lost"',
      '$.payment.amount expected Integer, got "1200"',
      '$["status"] expected "pending" | "paid" | "shipped" | "canceled", got "lost"',
      '$["payment"]["amount"] expected Integer, got "1200"'
    ], conform.problems(WrappingApiObject.new(data), "Shop::Contract::_Order").map(&:to_s)
  end

  def test_a_hash_with_indifferent_access_answers_the_brackets_and_no_reader
    problems = conform.problems(order["payment"].with_indifferent_access, "Shop::Contract::_Payment").map(&:to_s)
    assert_empty problems.grep(/\A\$\[/)
    assert_equal %w[$.id $.brand $.amount $.currency $.kind], problems.map { _1[/\A\S+/] }
  end

  def test_answers_says_which_readers_only_method_missing_answers
    answers = conform.answers(ApiObject.new(order), "Shop::Contract::_Order")
    assert_equal :def, answers[:id]
    assert_equal [:method_missing], answers.except(:id).values.uniq
    assert_equal({ id: :nothing, brand: :nothing, amount: :nothing, currency: :nothing, kind: :nothing },
                 conform.answers(order["payment"], "Shop::Contract::_Payment"))
  end

  def test_answers_refuses_a_type_that_is_not_an_interface
    error = assert_raises(SchemaSplint::Error) { conform.answers(order, "Shop::Contract::order") }
    assert_equal "Shop::Contract::order is not an interface", error.message
  end
end
