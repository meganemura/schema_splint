# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require_relative "../lib/schema_splint/cli"

# The existing code is left as it is: a client, and one model class that
# answers any name through method_missing over a with_indifferent_access hash.
# schema_splint only adds RBS, and Steep then holds every read to the spec.
class OverlayTest < Minitest::Test
  FIXTURE = File.expand_path("fixtures/shop", __dir__)

  EXISTING = <<~RUBY
    class ApiObject
      def initialize(hash) = @hash = hash.with_indifferent_access
      def [](key) = wrap(@hash[key])
      def method_missing(name, *) = wrap(@hash[name.to_s.gsub(/_([a-z])/) { $1.upcase }])
      def respond_to_missing?(*) = true

      private

      def wrap(value) = value.is_a?(Hash) ? ApiObject.new(value) : value
    end

    module Shop
      def self.order(id) = ApiObject.new(JSON.parse(fetch("/orders/\#{id}")))
    end
  RUBY

  # The one line the overlay asks of the existing code's RBS: what the client
  # returns. Nothing in the Ruby changes.
  CLIENT_RBS = <<~RBS
    module Shop
      def self.catalog: () -> Contract::_Catalog
      def self.order: (String id) -> Contract::_Order
      def self.fetch: (String path) -> String
    end
  RBS

  CALL_SITES = <<~RUBY
    order = Shop.order("ord_1")
    order.payment.amount + 1
    order[:payment][:currency].upcase
    order["lines"].sum(&:quantity)
    order.status == "paid"
    order.shipped_at&.then { Time.iso8601(_1) }
    order.delivery_date.upcase
    order.legacy_flag
    order[:legacyFlag]
    order.payment.amount.upcase
    order.metadata&.[]("size")&.upcase
    order[:metadata]&.[]("size").upcase
    Shop.catalog.prices&.[]("sku")&.abs
    Shop.catalog[:sales]&.[]("sku")&.abs
    Shop.catalog.labels&.[]("sku")&.upcase
    Shop.catalog.prices&.[]("sku")&.upcase
    Shop.catalog.prices&.[](1)
  RUBY

  def test_steep_reports_exactly_the_reads_the_contract_does_not_promise
    skip "steep is not installed" unless system("steep --version", out: File::NULL, err: File::NULL)
    Dir.mktmpdir do |dir|
      sig = File.join(dir, "sig")
      args = ["rbs", "--spec", File.join(FIXTURE, "openapi.yaml"), "--module", "Shop::Contract", "--out", File.join(sig, "shop_contract.rbs")]
      assert_equal 0, SchemaSplint::CLI.run(args, out: StringIO.new, err: $stderr)
      File.write(File.join(sig, "shop.rbs"), CLIENT_RBS)
      File.write(File.join(dir, "existing.rb"), EXISTING)
      File.write(File.join(dir, "app.rb"), CALL_SITES)
      File.write(File.join(dir, "Steepfile"), %(target :app do\n  check "app.rb"\n  signature "sig"\n  library "json", "time"\nend\n))

      out, = Open3.capture2e({ "LANG" => "C.UTF-8" }, "steep", "check", chdir: dir)
      out = out.force_encoding("UTF-8")
      errors = out.scan(/^app\.rb:(\d+):\d+: \[error\] (.*)$/).map { "#{_1}: #{_2}" }
      assert_equal [
        "7: Type `(::String | nil)` does not have method `upcase`",
        "8: Type `::Shop::Contract::_Order` does not have method `legacy_flag`",
        "9: Cannot find compatible overloading of method `[]` of type `::Shop::Contract::_Order`",
        "10: Type `::Integer` does not have method `upcase`",
        "12: Type `(::String | nil)` does not have method `upcase`",
        "16: Type `::Integer` does not have method `upcase`",
        "17: Cannot pass a value of type `::Integer` as an argument of type `::String`"
      ], errors, out
    end
  end
end
