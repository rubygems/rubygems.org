# frozen_string_literal: true

source "https://rubygems.org"

ruby file: ".ruby-version"

gem "rails", "~> 8.1.4.1"
gem "rails-i18n", "~> 8.1.2"

gem "aws-sdk-s3", "~> 1.247"
gem "aws-sdk-sqs", "~> 1.132"
gem "aws_advanced_ruby_driver_wrapper", "~> 1.1.0", require: "aws_advanced_ruby_driver_wrapper/postgresql"
gem "bootsnap", "~> 1.26"
gem "clearance", "~> 2.12"
# Pinned: verify any change against production ElastiCache memcached (1.6.22), below Dalli 5.1+'s documented 1.6.27 minimum.
gem "dalli", "5.5.0"
gem "datadog", "~> 2.49"
gem "dogstatsd-ruby", "~> 5.7"
gem "google-protobuf", "~> 4.37"
gem "faraday", "~> 2.16"
gem "faraday-retry", "~> 2.4"
gem "faraday-restrict-ip-addresses", "~> 0.3.0", require: "faraday/restrict_ip_addresses"
gem "flipper", "~> 1.5"
gem "flipper-active_record", "~> 1.4"
gem "flipper-ui", "~> 1.4"
gem "good_job", "~> 3.99"
gem "gravtastic", "~> 3.2"
gem "honeybadger", "~> 6.10.3", require: false
gem "http_accept_language", "~> 2.1"
gem "kaminari", "~> 1.3"
gem "mail", "~> 2.9"
gem "octokit", "~> 10.0"
gem "omniauth-github", "~> 2.0"
gem "omniauth", "~> 2.4"
gem "omniauth-rails_csrf_protection", "~> 2.0"
gem "openid_connect", "~> 2.5"
gem "pg", "~> 1.7"
gem "public_suffix", "~> 7.1"
gem "puma", "~> 8.2"
gem "puma-plugin-statsd", "~> 2.8"
gem "rack", "~> 3.2"
gem "rackup", "~> 2.3"
gem "rack-sanitizer", "~> 2.1"
gem "rbtrace", "~> 0.5.5"
gem "rdoc", "~> 8.1"
gem "roadie-rails", "~> 3.4"
gem "ruby-magic", "~> 0.6"
gem "shoryuken", "~> 7.0", require: false
gem "statsd-instrument", "~> 4.2"
gem "validates_formatting_of", "~> 0.9"
gem "opensearch-ruby", "~> 3.4"
gem "searchkick", "~> 6.2"
gem "faraday_middleware-aws-sigv4", "~> 1.0"
gem "xml-simple", "~> 1.1"
gem "rack-attack", "~> 6.8"
gem "rqrcode", "~> 3.2"
gem "rotp", "~> 6.4"
gem "pwned", "~> 2.4"
gem "webauthn", "~> 3.5"
gem "browser", "~> 6.2"
gem "bcrypt", "~> 3.1"
gem "blazer", "~> 3.5.2"
gem "maintenance_tasks", "~> 2.17"
gem "strong_migrations", "~> 2.8"
gem "phlex-rails", "~> 2.4"
gem "discard", "~> 2.0"
gem "user_agent_parser", "~> 2.21"
gem "pghero", "~> 4.1"
gem "faraday-multipart", "~> 1.2"
gem "sigstore", "~> 0.3.0"
gem "kramdown", "~> 2.6"
gem "zlib", "~> 3.3"
gem "rubyzip", "~> 3.7"
gem "yaml-schema", "~> 1.3"

# Admin dashboard
gem "avo", "~> 3.34"
gem "pagy", "~> 8.4"
gem "view_component", "~> 4.25.0"
gem "pundit", "~> 2.5"
gem "chartkick", "~> 5.3"
gem "groupdate", "~> 6.8"
gem "prop_initializer", "~> 1.0"

group :avo, optional: true do
  source "https://packager.dev/avo-hq/" do
    gem "avo-advanced", "~> 3.35"
  end
end

# Logging
gem "amazing_print", "~> 3.0"
gem "rails_semantic_logger", "~> 5.4"
gem "semantic_logger", "~> 5.2"
gem "pp", "0.6.4"

# Former default gems
gem "csv", "~> 3.3" # zeitwerk-2.6.12
gem "observer", "~> 0.1.2" # launchdarkly-server-sdk-8.0.0

# TODO: Remove this when the rails upstream merges the patch
# json 3.0 dropped the positional options hash from JSON.parse, which
# ActiveSupport::JSON.decode still uses (activesupport 8.1.3.1).
# The change is already merged in rails
gem "json", "< 3"

# Assets
gem "propshaft", "~> 1.3.2"
gem "importmap-rails", "~> 2.2"
gem "stimulus-rails", "~> 1.3" # this adds stimulus-loading.js so it must be available at runtime
gem "local_time", "~> 3.0"
gem "herb", "~> 0.11"

group :assets, :development do
  gem "tailwindcss-rails", "~> 4.7"
end

group :development, :test do
  gem "debug", "~> 1.11", require: "debug/prelude"
  gem "factory_bot_rails", "~> 6.5"
  gem "dotenv-rails", "~> 3.2"
  gem "lookbook", "~> 2.3"

  gem "brakeman", "~> 8.1", require: false

  # used to find n+1 queries
  gem "prosopite", "~> 2.5"
  gem "pg_query", "~> 6.2"

  # bundle show | rg rubocop | cut -d' ' -f4 | xargs bundle update
  gem "rubocop", "~> 1.93", require: false
  gem "rubocop-rails", "~> 2.38", require: false
  gem "rubocop-performance", "~> 1.27", require: false
  gem "rubocop-minitest", "~> 0.41", require: false
  gem "rubocop-capybara", "~> 3.1", require: false
  gem "rubocop-factory_bot", "~> 2.28", require: false
end

group :development do
  gem "rails-erd", "~> 2.2"
  gem "listen", "~> 3.10"
  gem "letter_opener", "~> 1.10"
  gem "letter_opener_web", "~> 3.0"
  gem "derailed_benchmarks", "~> 2.2"
  gem "memory_profiler", "~> 1.1"
end

group :test do
  gem "minitest", "~> 6.1", require: false
  gem "capybara", "~> 3.40"
  gem "launchy", "~> 3.1"
  gem "rack-test", "~> 2.3", require: "rack/test"
  gem "rails-controller-testing", "~> 1.0"
  gem "mocha", "~> 3.1", require: false
  gem "shoulda-context", "~> 3.0.0.rc1"
  gem "shoulda-matchers", "~> 8.0"
  gem "capybara-playwright-driver", "~> 0.5"
  gem "webmock", "~> 3.34"
  gem "simplecov", "~> 1.3", require: false
  gem "simplecov-cobertura", "~> 4.0", require: false
  gem "aggregate_assertions", "~> 0.3.0"
  gem "minitest-gcstats", "~> 1.3"
  gem "minitest-reporters", "~> 1.8"
end

gem "avo_upgrade", "~> 0.1.1", group: :development
