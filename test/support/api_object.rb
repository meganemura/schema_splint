# frozen_string_literal: true

require "active_support"
require "active_support/core_ext/hash/indifferent_access"

# The model the overlay test leaves unchanged: any name through
# method_missing over a with_indifferent_access hash, camelCase on the wire.
# One plain def is added, so a test can tell a def from method_missing.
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
