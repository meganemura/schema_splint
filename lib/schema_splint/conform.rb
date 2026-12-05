# rbs_inline: enabled
# frozen_string_literal: true

require "rbs"

module SchemaSplint
  # Holds a value from the wire against a type in RBS files, at runtime: the
  # data side of the contract that Steep checks on the code side. It reports
  # every place the value breaks the type, with its JSON path, so a fixture,
  # a recorded response, or a live response in the shadow can be fixed or
  # reported without guessing.
  #
  # Keys the type does not name are ignored, as a tolerant reader would.
  class Conform
    # One place a value breaks the type: its JSON path, the type it should
    # have, and what it holds.
    Problem = Data.define(
      :path, #: String
      :expected, #: String
      :actual #: String
    )

    class Problem
      #: () -> String
      def to_s = "#{path} expected #{expected.gsub(/(?<![\w:])::/, "")}, got #{actual}"
    end

    # The value broke the contract.
    class Broken < StandardError
      attr_reader :problems #: Array[Problem]

      # @rbs type: String
      # @rbs problems: Array[Problem]
      def initialize(type, problems)
        @problems = problems
        super(["does not conform to #{type}:", *problems.map { "  #{_1}" }].join("\n"))
      end
    end

    # @rbs signatures: Array[String]
    def initialize(*signatures)
      loader = RBS::EnvironmentLoader.new
      signatures.each { loader.add(path: Pathname(_1)) }
      @env = RBS::Environment.from_loader(loader).resolve_type_names
    end

    # @rbs value: untyped
    # @rbs type: String
    # @rbs return: Array[Problem]
    def problems(value, type)
      found = [] #: Array[Problem]
      check(value, RBS::Parser.parse_type(type.start_with?("::") ? type : "::#{type}"), "$", found)
      found
    end

    # @rbs value: untyped
    # @rbs type: String
    def check!(value, type)
      found = problems(value, type)
      raise Broken.new(type, found) unless found.empty?

      value
    end

    private

    # @rbs value: untyped
    # @rbs type: untyped
    # @rbs path: String
    # @rbs found: Array[Problem]
    def check(value, type, path, found)
      case type
      when RBS::Types::Alias
        decl = @env.type_alias_decls[type.name] or raise Error, "no type #{type.name} in the signatures"
        check(value, decl.decl.type, path, found)
      when RBS::Types::Optional
        check(value, type.type, path, found) unless value.nil?
      when RBS::Types::Union
        return if type.types.any? { problems_of(value, _1, path).empty? }

        found << Problem.new(path:, expected: type.to_s, actual: describe(value))
      when RBS::Types::Record then record(value, type, path, found)
      when RBS::Types::Literal
        found << Problem.new(path:, expected: type.to_s, actual: describe(value)) unless value == type.literal
      when RBS::Types::Bases::Bool
        found << Problem.new(path:, expected: "bool", actual: describe(value)) unless value == true || value == false
      when RBS::Types::Bases::Nil
        found << Problem.new(path:, expected: "nil", actual: describe(value)) unless value.nil?
      when RBS::Types::Bases::Any, RBS::Types::Bases::Top then nil
      when RBS::Types::ClassInstance then instance(value, type, path, found)
      else raise Error, "schema_splint does not check #{type} yet"
      end
    end

    # @rbs value: untyped
    # @rbs type: RBS::Types::Record
    # @rbs path: String
    # @rbs found: Array[Problem]
    def record(value, type, path, found)
      return found << Problem.new(path:, expected: "an object", actual: describe(value)) unless value.is_a?(Hash)

      fields = type.fields.transform_values { [_1, true] }.merge(type.optional_fields.transform_values { [_1, false] })
      fields.each do |key, (field, required)|
        at = "#{path}.#{key}"
        present, item = lookup(value, key)
        if present
          check(item, field, at, found)
        elsif required
          found << Problem.new(path: at, expected: field.to_s, actual: "nothing (the key is missing)")
        end
      end
    end

    # A body may come with string keys (JSON.parse), symbol keys
    # (symbolize_names), or either (with_indifferent_access).
    # @rbs hash: Hash[untyped, untyped]
    # @rbs key: untyped
    # @rbs return: [bool, untyped]
    def lookup(hash, key)
      [key, key.to_s, key.to_s.to_sym].uniq.each { return [true, hash[_1]] if hash.key?(_1) }
      [false, nil]
    end

    # @rbs value: untyped
    # @rbs type: RBS::Types::ClassInstance
    # @rbs path: String
    # @rbs found: Array[Problem]
    def instance(value, type, path, found)
      klass = Object.const_get(type.name.to_s)
      return found << Problem.new(path:, expected: type.to_s, actual: describe(value)) unless value.is_a?(klass)

      if value.is_a?(Array) && type.args.size == 1
        value.each_with_index { |item, index| check(item, type.args.first, "#{path}[#{index}]", found) }
      elsif value.is_a?(Hash) && type.args.size == 2
        value.each { |key, item| check(item, type.args.last, "#{path}.#{key}", found) }
      end
    end

    # @rbs value: untyped
    # @rbs type: untyped
    # @rbs path: String
    def problems_of(value, type, path)
      found = [] #: Array[Problem]
      check(value, type, path, found)
      found
    end

    # @rbs value: untyped
    def describe(value)
      case value
      when nil then "nil"
      when String then value.length > 40 ? "a String" : value.inspect
      when Integer, Float, true, false then "#{value.inspect} (#{value.class})"
      else "a #{value.class}"
      end
    end
  end
end
