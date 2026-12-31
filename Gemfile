source "https://rubygems.org"

ruby "3.2.2"

gem "rails", "~> 7.2.3"
gem "puma", ">= 5.0"

# Rails 7.2 does not work with json 3
gem "json", "~> 2.21"

# Background jobs: Slack waits at most 3 seconds, so the unsubscribe runs after we answer
gem "sidekiq", "~> 8.0"

# HTTP calls to Slack and the billing platforms
gem "rest-client", "~> 2.1"

group :development, :test do
  gem "dotenv-rails"
  gem "rubocop-rails-omakase", require: false
end

group :test do
  gem "minitest", "< 6"
  gem "webmock"
end
