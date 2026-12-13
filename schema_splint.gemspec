# frozen_string_literal: true

require_relative "lib/schema_splint/version"

Gem::Specification.new do |spec|
  spec.name = "schema_splint"
  spec.version = SchemaSplint::VERSION
  spec.authors = ["meganemura"]
  spec.summary = "Lay an OpenAPI document over existing Ruby code as RBS, so Steep holds the code to it and Conform holds the data to it."
  spec.homepage = "https://github.com/meganemura/schema_splint"
  spec.license = "MIT"
  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "rubygems_mfa_required" => "true"
  }
  spec.required_ruby_version = ">= 3.4.0"
  spec.files = Dir["lib/**/*.rb", "sig/manifest.yaml", "sig/**/*.rbs", "exe/*", "README.md", "README.ja.md", "LICENSE", "CHANGELOG.md"]
  spec.bindir = "exe"
  spec.executables = ["schema-splint"]
  # Conform reads RBS files at runtime. rbs is a gem bundled with Ruby, and
  # Steep, which reads the same files, depends on it too.
  spec.add_dependency "rbs", ">= 3.6", "< 5"
end
