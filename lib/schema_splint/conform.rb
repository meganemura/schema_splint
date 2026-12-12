# rbs_inline: enabled
# frozen_string_literal: true

require "json"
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
    # @rbs @env: RBS::Environment
    # @rbs @way: Symbol?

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
      # Which calls an interface check follows below: readers, brackets, or
      # both at the top.
      @way = nil #: Symbol?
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

    # How the object answers each reader of an interface: with a public
    # `def`, only through `method_missing`, or not at all. A reader that
    # `method_missing` answers is one a search for `def name` finds in the
    # RBS and nowhere in the application. This is a fact, not a break, so it
    # stays out of `problems`.
    # @rbs value: untyped
    # @rbs type: String
    # @rbs return: Hash[Symbol, :def | :method_missing | :nothing]
    def answers(value, type)
      parsed = RBS::Parser.parse_type(type.start_with?("::") ? type : "::#{type}")
      raise Error, "#{type} is not an interface" unless parsed.is_a?(RBS::Types::Interface)

      readers(interface_decl(parsed)).to_h do |member|
        name = member.name
        next [name, :def] if value.class.public_method_defined?(name)

        begin
          value.public_send(name)
          [name, :method_missing]
        rescue NoMethodError => e
          # The object's own NoMethodError for this name: nothing answers.
          # One raised further in, by what method_missing calls, means it
          # did answer.
          [name, e.name == name && e.receiver.equal?(value) ? :nothing : :method_missing]
        rescue StandardError
          [name, :method_missing]
        end
      end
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
      when RBS::Types::Interface then interface(value, type, path, found)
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
        at = member_path(path, key.to_s)
        present, item = lookup(value, key)
        if present
          check(item, field, at, found)
        elsif required
          found << Problem.new(path: at, expected: field.to_s, actual: "nothing (the key is missing)")
        end
      end
    end

    # A key like "ship.to" is one member, distinct from ship followed by to.
    #: (String path, String name) -> String
    def member_path(path, name)
      name.match?(/\A[A-Za-z_][A-Za-z0-9_]*\z/) ? "#{path}.#{name}" : "#{path}[#{JSON.generate(name)}]"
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
        map_entries(value, type.args.fetch(0), type.args.fetch(1), path, found)
      end
    end

    # @rbs value: Hash[untyped, untyped]
    # @rbs key_type: untyped
    # @rbs value_type: untyped
    # @rbs path: String
    # @rbs found: Array[Problem]
    def map_entries(value, key_type, value_type, path, found)
      value.each do |key, item|
        at = member_path(path, key.to_s)
        # JSON.parse(symbolize_names: true) turns map keys into symbols too.
        unless problems_of(key, key_type, at).empty? || (key.is_a?(Symbol) && problems_of(key.to_s, key_type, at).empty?)
          found << Problem.new(path: at, expected: "key of type #{key_type}", actual: describe(key))
        end
        check(item, value_type, at, found)
      end
    end

    # An object typed by an interface, such as a model that answers through
    # `method_missing`, is checked by calling what the interface declares:
    # every reader, and `[]` with every key. A call runs the object's own
    # name mapping and wrapping, which Steep takes on trust from the one RBS
    # line that says what the client returns.
    #
    # The readers and the brackets are followed as two chains (`$.payment`
    # goes on with readers, `$["payment"]` with brackets), so a nested object
    # is called twice, not once per way of reaching every level above it.
    # @rbs value: untyped
    # @rbs type: RBS::Types::Interface
    # @rbs path: String
    # @rbs found: Array[Problem]
    def interface(value, type, path, found)
      # nil answers nothing an interface declares; one problem says so
      # where a call per reader would say it once for each.
      return found << Problem.new(path:, expected: type.to_s, actual: "nil") if value.nil?

      decl = interface_decl(type)
      way = @way
      unless way == :brackets
        readers(decl).each do |member|
          at = "#{path}.#{member.name}"
          following(:readers) do
            answer = called(at, found) { value.public_send(member.name) }
            check(answer.first, return_type(member), at, found) if answer
          end
        end
      end
      brackets(value, decl, path, found) unless way == :readers
    end

    # @rbs value: untyped
    # @rbs decl: RBS::AST::Declarations::Interface
    # @rbs path: String
    # @rbs found: Array[Problem]
    def brackets(value, decl, path, found)
      bracket = decl.members.find { _1.is_a?(RBS::AST::Members::MethodDefinition) && _1.name == :[] }
      return unless bracket.is_a?(RBS::AST::Members::MethodDefinition)

      bracket.overloads.each do |overload|
        function = overload.method_type.type #: untyped
        keys = function.required_positionals.first&.type
        by_string = nil #: Array[Problem]?
        # A map has no literal keys to probe. A hash exposes the entries
        # we can check without guessing a name on an opaque model.
        if keys.is_a?(RBS::Types::ClassInstance) && keys.name.to_s == "::String" && value.is_a?(Hash)
          map_entries(value, keys, function.return_type, path, found)
          next
        end
        (keys.is_a?(RBS::Types::Union) ? keys.types : [keys]).each do |literal|
          next unless literal.is_a?(RBS::Types::Literal)

          at = "#{path}[#{literal.literal.inspect}]"
          mine = [] #: Array[Problem]
          following(:brackets) do
            answer = called(at, mine) { value[literal.literal] }
            check(answer.first, function.return_type, at, mine) if answer
          end
          # A symbol key that breaks the way the string key does adds nothing.
          next if by_string && mine.map { [_1.expected, _1.actual] } == by_string.map { [_1.expected, _1.actual] }

          by_string ||= mine
          found.concat(mine)
        end
      end
    end

    # @rbs type: RBS::Types::Interface
    # @rbs return: RBS::AST::Declarations::Interface
    def interface_decl(type)
      entry = @env.interface_decls[type.name] or raise Error, "no interface #{type.name} in the signatures"
      entry.decl
    end

    # The readers of an interface: the methods it declares with no
    # parameters, other than `[]`.
    # @rbs decl: RBS::AST::Declarations::Interface
    # @rbs return: Array[RBS::AST::Members::MethodDefinition]
    def readers(decl)
      decl.members.filter_map do |member|
        next unless member.is_a?(RBS::AST::Members::MethodDefinition) && member.name != :[]

        function = member.overloads.first&.method_type&.type
        member if function.is_a?(RBS::Types::Function) && function.param_to_s.empty?
      end
    end

    # @rbs member: RBS::AST::Members::MethodDefinition
    # @rbs return: untyped
    def return_type(member)
      function = member.overloads.first&.method_type&.type #: untyped
      function.return_type
    end

    # Runs one call the interface declares. A call that raises is a break
    # at that path: the object does not answer what the type promises.
    # @rbs path: String
    # @rbs found: Array[Problem]
    # @rbs &block: () -> untyped
    # @rbs return: [untyped]?
    def called(path, found)
      [yield]
    rescue StandardError => e
      found << Problem.new(path:, expected: "an answer", actual: "#{e.class}: #{e.message.lines.first.to_s.chomp[0, 120]}")
      nil
    end

    # @rbs way: Symbol
    # @rbs &block: () -> void
    def following(way)
      outer = @way
      begin
        @way = way
        yield
      ensure
        @way = outer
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
