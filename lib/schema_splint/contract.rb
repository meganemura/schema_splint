# rbs_inline: enabled
# frozen_string_literal: true

module SchemaSplint
  # Writes an OpenAPI document as RBS: one type alias per schema, as records
  # with the wire's own string keys, plus one alias per operation's success
  # body. That RBS file is the contract in Ruby's terms. Steep holds the
  # application's code to it, and Conform holds data (test fixtures, recorded
  # responses, live responses in the shadow) to the very same file, so the two
  # sides are checked against one thing.
  #
  # Formats stay strings (a date-time is a String on the wire); turning them
  # into Time is the application's translation, not the contract's.
  class Contract
    # @rbs @spec: Spec
    # @rbs @module_name: String
    # @rbs @map_names: Hash[String, String]
    # @rbs @objects: bool
    # @rbs @expanding: Array[String]

    # @rbs spec: Spec
    # @rbs module_name: String
    def initialize(spec, module_name)
      @spec = spec
      @module_name = module_name
      @map_names = {}
      @objects = false
      @expanding = []
    end

    # The name an alias gets: OrderPage -> order_page.
    # @rbs name: String
    # @rbs return: String
    def self.alias_name(name)
      snake = SchemaSplint.snake(name.gsub(/[^A-Za-z0-9_]/, "_"))
      snake.match?(/\A[a-z_]/) ? snake : "t_#{snake}"
    end

    # The interface name for a schema: Order -> _Order.
    # @rbs name: String
    # @rbs return: String
    def self.interface_name(name)
      "_" + name.gsub(/[^A-Za-z0-9]+/, "_").sub(/\A./, &:upcase)
    end

    #: () -> String
    def to_rbs
      @map_names.clear
      lines = ["# Written by schema_splint from #{File.basename(@spec.path)}. Do not edit; change the spec and run it again.", ""]
      body = [] #: Array[String]
      @spec.schema_names.each do |name|
        schema = @spec.schema(name) || {}
        body << "type #{Contract.alias_name(name)} = #{type_of(schema)}"
        target = @spec.deref(schema)
        body.concat(interface(name, target)) if object_schema?(target)
      end
      @map_names.each do |result, name|
        body.concat(["interface #{name}", "  def []: (String) -> #{result}", "end"])
      end
      body << "" unless body.empty?
      @spec.operation_ids.each do |id|
        op = @spec.operation(id)
        (op.operation["responses"] || {}).each do |status, response|
          next unless status.to_s.match?(/\A2(\d\d|XX)\z/)

          content = @spec.deref(response)["content"] || {}
          media = content.keys.find { _1 == "application/json" || _1.end_with?("+json") }
          schema = media && content.dig(media, "schema")
          next unless schema

          body << "# #{op.verb.upcase} #{op.template} #{status}"
          body << "type #{Contract.alias_name(id)}_#{status.to_s.downcase} = #{type_of(schema)}"
        end
      end
      nest = @module_name.split("::")
      opening = nest.each_with_index.map { |n, i| "#{"  " * i}module #{n}" }
      closing = nest.each_index.reverse_each.map { "#{"  " * _1}end" }
      inner = body.map { _1.empty? ? "" : "#{"  " * nest.size}#{_1}" }
      (lines + opening + inner + closing).join("\n") + "\n"
    end

    private

    # Object-like values (a model built on method_missing, a hash with
    # indifferent access) are typed by an interface, not a record: Steep holds
    # a value to an interface by its methods, whatever its class, so the
    # existing class needs no change and no RBS of its own. A reader per field
    # and one `[]` overload per key, string or symbol, mean a name or a key the
    # spec does not have is a type error.
    # @rbs name: String
    # @rbs schema: Hash[String, untyped]
    # @rbs return: Array[String]
    def interface(name, schema)
      required = Array(schema["required"])
      fields = (schema["properties"] || {}).map do |key, property|
        type = with_objects { type_of(property) }
        type = optional(type) unless required.include?(key)
        [key, type]
      end
      readers = fields.filter_map do |key, type|
        reader = SchemaSplint.snake(key)
        next unless reader.match?(/\A[a-z_][a-z0-9_]*\z/) && !TAKEN_READERS.include?(reader)

        "  def #{reader}: () -> #{type}"
      end
      keys = fields.map.with_index do |(key, type), index|
        # String#inspect escapes Ruby interpolation markers. RBS decodes
        # that extra backslash as a NUL, changing the key on the wire.
        literal = JSON.generate(key)
        symbol = key.match?(/\A[A-Za-z_]\w*\z/) ? ":#{key}" : ":#{literal}"
        "#{index.zero? ? "  def []: " : "        | "}(#{literal} | #{symbol}) -> #{type}"
      end
      extra = schema["additionalProperties"]
      if fields.empty? && extra.is_a?(Hash) && !extra.empty?
        # Unlike a required field, a particular map key need not exist.
        item = with_objects { type_of(extra) }
        keys << "  def []: (String) -> #{optional(item)}"
      end
      ["interface #{Contract.interface_name(name)}", *readers, *keys, "end"]
    end

    # Names every object already answers; a field with one of these names is
    # reached through `[]` only.
    TAKEN_READERS = %w[class hash method send object_id display freeze dup clone then tap inspect to_s].freeze

    # @rbs schema: Hash[String, untyped]
    # @rbs return: bool
    def object_schema?(schema) = schema["type"] == "object" || (schema["type"].nil? && schema.key?("properties"))

    # @rbs &block: () -> String
    # @rbs return: String
    def with_objects
      @objects = true
      yield
    ensure
      @objects = false
    end

    # @rbs type: String
    # @rbs return: String
    def optional(type)
      return type if type == "nil" || type == "untyped" || type.end_with?("?")

      type.match?(/\A[\w:]+\z/) || (type.start_with?("(") && type.end_with?(")")) ? "#{type}?" : "(#{type})?"
    end

    # @rbs node: Hash[String, untyped]
    # @rbs return: String
    def type_of(node)
      if (ref = node["$ref"])
        unless ref.is_a?(String) && ref.start_with?("#/components/schemas/")
          raise Error, "#{@spec.path}: $ref #{ref} is not a local schema"
        end

        target = @spec.deref(node)
        segment = ref.delete_prefix("#/components/schemas/")
        return nullable(inline_reference(ref, target), node) if segment.include?("/")

        name = segment.gsub("~1", "/").gsub("~0", "~")
        return nullable(Contract.interface_name(name), node) if @objects && object_schema?(target)

        return nullable(Contract.alias_name(name), node)
      end

      if (parts = node["allOf"])
        return "untyped" if @objects

        merged = parts.map { @spec.deref(_1) }
        return nullable(record(merged.flat_map { (_1["properties"] || {}).to_a }.to_h, merged.flat_map { Array(_1["required"]) }), node)
      end
      if (parts = node["oneOf"] || node["anyOf"])
        return nullable(union(parts.map { type_of(_1) }), node)
      end

      types = Array(node["type"])
      null = types.include?("null")
      types -= ["null"]
      return "nil" if null && types.empty?

      if (values = node["enum"])
        raise Error, "#{@spec.path}: empty enum has no values" if values.empty?
        return "nil" if values == [nil]

        # Inspecting an array or object would give a tuple or record, which
        # is a structural type and cannot enforce equality to the enum value.
        literals = values.compact.map do |value|
          case value
          when String, Integer, true, false then JSON.generate(value)
          else raise Error, "#{@spec.path}: no RBS literal for enum value #{value.inspect}"
          end
        end
        return nullable(union(literals), node, force: values.include?(nil) || null)
      end

      kinds = types.map do |type|
        case type
        when "string" then "String"
        when "integer" then "Integer"
        when "number" then "(Float | Integer)"
        when "boolean" then "bool"
        when "array" then "Array[#{type_of(node["items"] || {})}]"
        when "object" then object(node)
        else "untyped"
        end
      end
      kinds = [object(node)] if kinds.empty? && (node["properties"] || node["additionalProperties"])
      kinds = ["untyped"] if kinds.empty?
      nullable(union(kinds), node, force: null)
    end

    # Only top-level schemas have aliases. An array index or a property
    # name at the end of a longer pointer can name an unrelated schema.
    #: (String ref, Hash[String, untyped] target) -> String
    def inline_reference(ref, target)
      raise Error, "#{@spec.path}: recursive inline $ref #{ref}" if @expanding.include?(ref)

      @expanding << ref
      begin
        type_of(target)
      ensure
        @expanding.pop
      end
    end

    # Inline maps with the same lookup result share a structural type. A
    # generated name must leave even a later schema its own interface name.
    #: (String result) -> String
    def map_name(result)
      @map_names[result] ||= begin
        taken = @spec.schema_names.map { Contract.interface_name(_1) } + @map_names.values
        index = @map_names.size + 1
        index += 1 while taken.include?("_StringMap#{index}")
        "_StringMap#{index}"
      end
    end

    # An unnamed model with fixed fields has no declared interface. A map
    # needs only a string lookup, even if its class is not a Hash.
    # @rbs node: Hash[String, untyped]
    # @rbs return: String
    def object(node)
      properties = node["properties"] || {}
      extra = node["additionalProperties"]
      if @objects
        return map_name(optional(type_of(extra))) if properties.empty? && extra.is_a?(Hash) && !extra.empty?

        return "untyped"
      end
      return record(properties, Array(node["required"])) unless properties.empty?
      return "Hash[String, #{type_of(extra)}]" if extra.is_a?(Hash) && !extra.empty?

      "Hash[String, untyped]"
    end

    # @rbs properties: Hash[String, Hash[String, untyped]]
    # @rbs required: Array[String]
    # @rbs return: String
    def record(properties, required)
      return "Hash[String, untyped]" if properties.empty?

      fields = properties.map { |key, schema| "#{"?" unless required.include?(key)}#{JSON.generate(key)} => #{type_of(schema)}" }
      "{ #{fields.join(", ")} }"
    end

    # @rbs types: Array[String]
    # @rbs return: String
    def union(types)
      types = types.uniq
      types.size == 1 ? types.first.to_s : "(#{types.join(" | ")})"
    end

    # @rbs type: String
    # @rbs node: Hash[String, untyped]
    # @rbs force: untyped
    # @rbs return: String
    def nullable(type, node, force: false)
      return type unless force || node["nullable"] == true

      optional(type)
    end
  end
end
