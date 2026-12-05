# frozen_string_literal: true

source "https://rubygems.org"

gemspec

gem "minitest", "6.0.6"
# Only the test that reads a with_indifferent_access hash uses it.
gem "activesupport", "8.1.4.1"

# The tests run Steep on the RBS that schema_splint writes, and CI checks
# lib/ with Steep against the signatures rbs-inline writes.
group :types do
  gem "steep", "2.1.0", require: false
  gem "rbs-inline", "0.14.0", require: false
end
