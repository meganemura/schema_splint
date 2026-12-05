source "https://rubygems.org"

gemspec

group :development do
  gem "minitest", "= 6.0.6"
  # Only test/indifferent_test.rb uses it, to check reads through with_indifferent_access.
  gem "activesupport", "= 8.1.4.1"
end

# Steep checks the generated Ruby against the generated RBS. Neither runs at runtime.
group :types do
  gem "steep", "2.1.0", require: false
  gem "rbs-inline", "0.14.0", require: false
end
