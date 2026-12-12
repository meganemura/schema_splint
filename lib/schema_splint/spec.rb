# rbs_inline: enabled
# frozen_string_literal: true

require "json"
require "yaml"

module SchemaSplint
  # Reads one OpenAPI document and answers questions about its schemas and
  # operations. It resolves only local references (`#/components/...`): a
  # reference into another file is refused, because guessing what that file
  # holds would let the generated types drift from the real contract.
  class Spec
    # @rbs @doc: Hash[String, untyped]

    attr_reader :path #: String

    # @rbs path: String
    def self.load(path)
      text = File.read(path)
      doc = path.end_with?(".json") ? JSON.parse(text) : YAML.safe_load(text, aliases: false)
      raise Error, "#{path}: not an OpenAPI document" unless doc.is_a?(Hash) && doc["openapi"]

      new(path, doc)
    end

    # @rbs path: String
    # @rbs doc: Hash[String, untyped]
    def initialize(path, doc)
      @path = path
      @doc = doc
    end

    # @rbs name: String
    # @rbs return: Hash[String, untyped]?
    def schema(name)
      @doc.dig("components", "schemas", name)
    end

    #: () -> Array[String]
    def schema_names
      (@doc.dig("components", "schemas") || {}).keys
    end

    # An id comes from `operation_ids`, so one the document lacks is a caller's
    # mistake, raised here rather than handed on as nil.
    # @rbs id: String
    # @rbs return: Operation
    def operation(id)
      (@doc["paths"] || {}).each do |template, item|
        item.each do |verb, op|
          next unless op.is_a?(Hash) && op["operationId"] == id

          params = Array(item["parameters"]) + Array(op["parameters"])
          return Operation.new(id:, verb: verb.to_sym, template:, parameters: params.map { deref(_1) }, operation: op)
        end
      end
      raise Error, "#{path}: no operation #{id}"
    end

    #: () -> Array[String]
    def operation_ids
      (@doc["paths"] || {}).flat_map { |_, item| item.values.filter_map { _1["operationId"] if _1.is_a?(Hash) } }
    end

    # Follows `$ref` until a real object is reached.
    # @rbs node: Hash[String, untyped]
    # @rbs return: Hash[String, untyped]
    def deref(node)
      seen = [] #: Array[String]
      while (ref = node["$ref"])
        raise Error, "#{path}: $ref #{ref} points outside this document; bundle the spec first" unless ref.is_a?(String) && ref.start_with?("#/")
        raise Error, "#{path}: $ref cycle at #{ref}" if seen.include?(ref)

        seen << ref
        node = pointer(ref) || raise(Error, "#{path}: $ref #{ref} points at nothing")
      end
      node
    end

    Operation = Data.define(
      :id,         #: String
      :verb,       #: Symbol
      :template,   #: String
      :parameters, #: Array[Hash[String, untyped]]
      :operation   #: Hash[String, untyped]
    )

    private

    # A decimal segment indexes an array but stays a string in an object.
    # Splitting with a limit keeps the empty key after a trailing slash.
    #: (String ref) -> Hash[String, untyped]?
    def pointer(ref)
      current = @doc #: untyped
      ref.split("/", -1).drop(1).each do |part|
        case current
        when Hash
          current = current[part.gsub("~1", "/").gsub("~0", "~")]
        when Array
          return unless part.match?(/\A(?:0|[1-9][0-9]*)\z/) && part.size <= current.size.to_s.size

          current = current[part.to_i]
        else
          return
        end
      end
      current if current.is_a?(Hash)
    end
  end
end
