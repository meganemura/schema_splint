# rbs_inline: enabled
# frozen_string_literal: true

require_relative "schema_splint/version"
require_relative "schema_splint/spec"
require_relative "schema_splint/contract"

# Lays an OpenAPI document over existing Ruby code as RBS, without writing any
# Ruby: Steep holds the code to the contract, and Conform holds the data to it.
module SchemaSplint
  class Error < StandardError; end

  # The Ruby name a spec name gets: shippedAt -> shipped_at.
  # @rbs key: String
  def self.snake(key)
    key.gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').gsub(/([a-z\d])([A-Z])/, '\1_\2').tr("-", "_").downcase
  end
end
