# frozen_string_literal: true

require_relative "lib/schema_splint/version"

Gem::Specification.new do |spec|
  spec.name = "schema_splint"
  spec.version = SchemaSplint::VERSION
  spec.summary = "Lay an OpenAPI contract over existing Ruby code as RBS, and check data against it"
  spec.license = "MIT"
  spec.authors = ["meganemura"]
  spec.required_ruby_version = ">= 3.3"
  spec.files = Dir["lib/**/*.rb", "exe/*", "README.md", "LICENSE"]
  spec.bindir = "exe"
  spec.executables = ["schema-splint"]
  # Conform reads RBS files at runtime. rbs is a gem bundled with Ruby.
  spec.add_dependency "rbs", ">= 3.6"
end
