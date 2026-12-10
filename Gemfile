# frozen_string_literal: true

source "https://rubygems.org"

gemspec

gem "minitest", "6.0.6"
# The tests that read a with_indifferent_access hash, and the model built
# on one, use it.
gem "activesupport", "8.1.4.1"

# hegeltest needs Ruby 3.4; CI runs the property tests there only.
group :hegel do
  gem "hegeltest", "0.5.8"
end

# The tests run Steep on the RBS that schema_splint writes, and CI checks
# lib/ with Steep against the signatures rbs-inline writes.
group :types do
  gem "steep", "2.1.0", require: false
  gem "rbs-inline", "0.14.0", require: false
end
