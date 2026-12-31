ENV["RAILS_ENV"] ||= "test"

# Set before the app loads so a local .env can never point the tests at a real platform or workspace
ENV.update(
  "SLACK_SIGNING_SECRET" => "test-secret",
  "SLACK_BOT_TOKEN" => "xoxb-test",
  "SLACK_QA_CHANNEL_ID" => "C_QA",
  "LK_URL" => "http://lk.test",
  "LK_EMAIL" => "bot@example.com",
  "LK_PASSWORD" => "secret",
  "TAMAITUK_PUNCH_URL" => "http://punch.test",
  "TAMAITUK_PUNCH_EMAIL" => "bot@example.com",
  "TAMAITUK_PUNCH_PASSWORD" => "secret",
  "TAMAITUK_TROIKA_URL" => "http://troika.test",
  "TAMAITUK_TROIKA_EMAIL" => "bot@example.com",
  "TAMAITUK_TROIKA_PASSWORD" => "secret",
  "LILM_KENYA_URL" => "http://kenya.test",
  "LILM_KENYA_EMAIL" => "bot@example.com",
  "LILM_KENYA_PASSWORD" => "secret"
)

require_relative "../config/environment"
require "rails/test_help"
require "webmock/minitest"
require "sidekiq/testing"

Sidekiq::Testing.fake!

class ActiveSupport::TestCase
  setup do
    Sidekiq::Job.clear_all
    BillingPlatform::AppList.clear
  end

  LK = "http://lk.test/v1/support"
  PUNCH = "http://punch.test/v1/support"
  TROIKA = "http://troika.test/v1/support"
  KENYA = "http://kenya.test/v1/support"

  def stub_apps(*names, platform: LK)
    apps = names.map { |name| { code: name.downcase, name: } }
    stub_request(:get, "#{platform}/apps").with(basic_auth: %w[bot@example.com secret])
                                          .to_return(body: { code: 1000, apps: }.to_json)
  end

  def stub_unsubscribe(platform = LK, status: 200, **body)
    stub_request(:post, "#{platform}/unsubscribe").with(basic_auth: %w[bot@example.com secret])
                                                  .to_return(status:, body: body.to_json)
  end

  def stub_slack(method, ok: true)
    stub_request(:post, "https://slack.com/api/#{method}").to_return(body: { ok: }.to_json)
  end
end
