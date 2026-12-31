module Slack
  #
  # The Slack Web API methods the bot needs. Needs SLACK_BOT_TOKEN.
  #
  # Failures are logged, never raised: a Slack problem must not look like a failed unsubscribe.
  #
  class WebApi
    BASE_URL = "https://slack.com/api/"
    TIMEOUT_SECONDS = 10

    # Opens a form or notice. Must be called within 3 seconds of the click that gave the trigger_id.
    def open_view(trigger_id:, view:)
      call("views.open", trigger_id:, view:)
    end

    # Replaces an open form. Slack ignores it if the form changed since the hash was made.
    def update_view(view_id:, hash:, view:)
      call("views.update", view_id:, hash:, view:)
    end

    # Posts a reply in a thread.
    def post_reply(channel:, thread_ts:, text:)
      call("chat.postMessage", channel:, thread_ts:, text:, unfurl_links: false)
    end

    private

    def call(method, payload)
      response = RestClient::Request.execute(
        method: :post,
        url: "#{BASE_URL}#{method}",
        payload: payload.to_json,
        headers: { authorization: "Bearer #{ENV['SLACK_BOT_TOKEN']}", content_type: "application/json; charset=utf-8" },
        timeout: TIMEOUT_SECONDS
      )

      body = JSON.parse(response.body)
      Rails.logger.error "Slack #{method} failed: #{body['error']} #{body['response_metadata']}" unless body["ok"]
      body["ok"]
    rescue StandardError => e
      Rails.logger.error "Slack #{method} failed: #{e.class} #{e.message}"
      false
    end
  end
end
