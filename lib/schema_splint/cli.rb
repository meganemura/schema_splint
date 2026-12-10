# rbs_inline: enabled
# frozen_string_literal: true

require "fileutils"
require "json"
require_relative "../schema_splint"

module SchemaSplint
  # The schema_splint command. `rbs` writes the contract as RBS (or, with --check,
  # fails when the written file is stale); `conform` holds JSON files to it.
  module CLI
    USAGE = <<~TEXT
      usage: schema-splint rbs --spec OPENAPI --module NAME --out FILE [--check]
             schema-splint conform --sig DIR --type NAME JSON_FILE...
    TEXT

    # A caller that embeds the command, or tests it, captures its output in
    # a StringIO. The method type is a `#:` comment because rbs-inline drops
    # `@rbs out:`: `out` is an RBS keyword.
    #: (Array[String] argv, ?out: IO | StringIO, ?err: IO | StringIO) -> Integer
    def self.run(argv, out: $stdout, err: $stderr)
      command, *args = argv
      case command
      when "rbs" then rbs(args, out:, err:)
      when "conform" then conform(args, out:, err:)
      else
        err.puts USAGE
        2
      end
    end

    # Writes the spec as RBS. With --check it writes nothing and fails when
    # the file differs, so a spec change reaches Steep through a reviewed diff.
    #: (Array[String] args, out: IO | StringIO, err: IO | StringIO) -> Integer
    def self.rbs(args, out:, err:)
      check = !args.delete("--check").nil?
      options = args.each_slice(2).to_h
      spec, module_name, path = options.values_at("--spec", "--module", "--out")
      unless spec && module_name && path && options.size == 3
        err.puts USAGE
        return 2
      end

      text = Contract.new(Spec.load(spec), module_name).to_rbs
      return 0 if File.exist?(path) && File.read(path) == text
      if check
        err.puts "stale: #{path}; run schema-splint rbs"
        return 1
      end

      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, text)
      out.puts "wrote #{path}"
      0
    rescue Error => e
      err.puts e.message
      1
    end

    # Checks JSON files (fixtures, recorded responses) against an RBS type.
    #: (Array[String] args, out: IO | StringIO, err: IO | StringIO) -> Integer
    def self.conform(args, out:, err:)
      sigs = [] #: Array[String]
      type = nil #: String?
      files = [] #: Array[String]
      until args.empty?
        arg = args.shift.to_s
        case arg
        when "--sig" then sigs << args.shift.to_s
        when "--type" then type = args.shift
        else files << arg
        end
      end
      if sigs.empty? || type.nil? || files.empty?
        err.puts USAGE
        return 2
      end

      require_relative "conform"
      checker = Conform.new(*sigs)
      broken = files.count do |file|
        problems = checker.problems(JSON.parse(File.read(file)), type)
        problems.each { out.puts "#{file}: #{_1}" }
        !problems.empty?
      end
      broken.zero? ? 0 : 1
    rescue Error, JSON::ParserError => e
      err.puts e.message
      1
    end
  end
end
