module Slack
  #
  # POST /slack/interactions
  #
  # Slack sends every shortcut click, platform choice and form submit here. It waits at most 3 seconds for an answer, so the
  # unsubscribe itself runs in UnsubscribeJob.
  #
  class InteractionsController < ApplicationController
    # Must match the shortcut's Callback ID in the Slack app settings
    SHORTCUT_CALLBACK_ID = "deactivate_user"

    before_action :verify_slack_signature

    def create
      payload = JSON.parse(params[:payload].to_s)

      case payload.values_at("type", "callback_id")
      when [ "message_action", SHORTCUT_CALLBACK_ID ] then open_form(payload)
      when [ "block_actions", nil ] then update_form(payload)
      when [ "view_submission", nil ] then submit_form(payload)
      else head :ok
      end
    rescue JSON::ParserError
      head :bad_request
    end

    private

    # The shortcut was chosen on a message: show an empty form. Requests can be images, so nothing is read from them.
    def open_form(payload)
      channel = payload.dig("channel", "id")
      message = payload["message"] || {}

      view = if channel == ENV["SLACK_QA_CHANNEL_ID"]
        # Reply in the request's thread, or in the thread it is already part of
        metadata = { channel:, thread_ts: message["thread_ts"] || message["ts"] }
        UnsubscribeForm.view(metadata:)
      else
        UnsubscribeForm.notice("This shortcut only works in the QA chat channel.")
      end

      WebApi.new.open_view(trigger_id: payload["trigger_id"], view:)
      head :ok
    end

    # A platform was chosen in the form: show that platform's services.
    def update_form(payload)
      view = payload["view"] || {}
      return head(:ok) unless view["callback_id"] == UnsubscribeForm::CALLBACK_ID

      WebApi.new.update_view(view_id: view["id"], hash: view["hash"], view: UnsubscribeForm.new(view).updated_view)
      head :ok
    end

    # The form was submitted: check it, then unsubscribe in the background.
    def submit_form(payload)
      view = payload["view"] || {}
      return head(:ok) unless view["callback_id"] == UnsubscribeForm::CALLBACK_ID

      form = UnsubscribeForm.new(view)
      return render(json: { response_action: "errors", errors: form.errors }) if form.errors.any?

      UnsubscribeJob.perform_async(
        "platform" => form.platform.code,
        "short_code" => form.short_code,
        "apps" => form.apps.map { |app| { "code" => app.code, "name" => app.name } },
        "phone" => form.phone,
        "user" => payload.dig("user", "id"),
        "channel" => form.metadata["channel"],
        "thread_ts" => form.metadata["thread_ts"]
      )

      # An empty answer closes the form
      head :ok
    end

    def verify_slack_signature
      valid = RequestVerifier.valid?(
        timestamp: request.headers["X-Slack-Request-Timestamp"],
        signature: request.headers["X-Slack-Signature"],
        body: request.raw_post
      )

      head :unauthorized unless valid
    end
  end
end
