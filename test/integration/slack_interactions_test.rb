require "test_helper"

class SlackInteractionsTest < ActionDispatch::IntegrationTest
  setup { stub_apps("Content", "Games") }

  def post_payload(payload, secret: "test-secret")
    body = URI.encode_www_form(payload: payload.to_json)
    timestamp = Time.now.to_i.to_s
    signature = "v0=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "v0:#{timestamp}:#{body}")}"

    post "/slack/interactions", params: body, headers: {
      "Content-Type" => "application/x-www-form-urlencoded",
      "X-Slack-Request-Timestamp" => timestamp,
      "X-Slack-Signature" => signature
    }
  end

  def shortcut(channel: "C_QA", message: { ts: "1.1", text: "Please deactivate 071 000 0002 from Content" })
    { type: "message_action", callback_id: "deactivate_user", trigger_id: "T1", channel: { id: channel }, message: }
  end

  def state(platform:, phone:, service: nil, service_platform: platform)
    values = { platform: { value: { selected_option: { value: platform } } }, phone: { value: { value: phone } } }
    if service
      option = { value: service, text: { type: "plain_text", text: service.capitalize } }
      values["service_#{service_platform}"] = { value: { selected_option: option } }
    end
    { values: }
  end

  def submission(phone: "071 000 0002", platform: "lk", service: "content", **other)
    {
      type: "view_submission",
      user: { id: "U1" },
      view: {
        callback_id: "unsubscribe_form",
        private_metadata: { channel: "C_QA", thread_ts: "1.1" }.to_json,
        state: state(platform:, phone:, service:, **other)
      }
    }
  end

  def platform_chosen(platform, phone: "353249262292")
    {
      type: "block_actions",
      actions: [ { block_id: "platform", action_id: "value" } ],
      view: {
        id: "V1", hash: "H1", callback_id: "unsubscribe_form",
        private_metadata: { channel: "C_QA", thread_ts: "1.1" }.to_json,
        state: state(platform:, phone:)
      }
    }
  end

  # The form the bot sent to Slack
  def sent_view(method)
    view = nil
    assert_requested(:post, "https://slack.com/api/#{method}", times: 1) do |request|
      view = JSON.parse(request.body)["view"]
    end
    view
  end

  def element(view, block_id)
    view["blocks"].find { |block| block["block_id"] == block_id }&.fetch("element")
  end

  def labels(element)
    element["options"].map { |option| option["text"]["text"] }
  end

  test "rejects requests that are not signed by Slack" do
    post_payload(submission, secret: "wrong")

    assert_response :unauthorized
    assert_empty UnsubscribeJob.jobs
  end

  test "the shortcut opens an empty form, whatever the message says" do
    stub_slack("views.open")

    post_payload(shortcut(message: { ts: "1.1", text: "353249262292, 22979, tamaituk" }))

    assert_response :ok
    view = sent_view("views.open")
    assert_equal %w[platform phone], view["blocks"].filter_map { |block| block["block_id"] }
    assert_not element(view, "phone").key?("initial_value")
    assert_equal [ "Jam LK", "Tamaituk Jam", "Tamaituk Citron", "Tamaituk Punch", "Tamaituk Troika",
                   "Lil'm Kenya" ],
                 labels(element(view, "platform"))
    assert_not element(view, "platform").key?("initial_option")
    assert view["blocks"].first["dispatch_action"]
    assert_equal({ "channel" => "C_QA", "thread_ts" => "1.1" }, JSON.parse(view["private_metadata"]))
  end

  test "choosing a platform shows its services, with apps of the same short code together" do
    stub_slack("views.update")

    post_payload(platform_chosen("tamaituk_troika"))

    assert_response :ok
    view = sent_view("views.update")
    assert_equal [ "27905 – Gameverse", "27224 – Bookverse + Dramaverse" ], labels(element(view, "service_tamaituk_troika"))
    assert_equal "tamaituk_troika", element(view, "platform")["initial_option"]["value"]
    assert_equal "353249262292", element(view, "phone")["initial_value"]
    assert_equal "1.1", JSON.parse(view["private_metadata"])["thread_ts"]
    assert_requested(:post, "https://slack.com/api/views.update") do |request|
      JSON.parse(request.body).values_at("view_id", "hash") == %w[V1 H1]
    end
  end

  test "choosing LK shows the apps it lists itself" do
    stub_slack("views.update")

    post_payload(platform_chosen("lk"))

    assert_equal %w[Content Games], labels(element(sent_view("views.update"), "service_lk"))
  end

  test "choosing Kenya shows the apps it lists itself and warns about the blacklist" do
    stub_apps("Games", platform: KENYA)
    stub_slack("views.update")

    post_payload(platform_chosen("lilm_kenya"))

    view = sent_view("views.update")
    assert_equal %w[Games], labels(element(view, "service_lilm_kenya"))
    assert_includes view.to_json, "*blacklists*"
  end

  test "LK does not warn about a blacklist" do
    stub_slack("views.update")

    post_payload(platform_chosen("lk"))

    assert_not_includes sent_view("views.update").to_json, "blacklists"
  end

  test "splits more apps than Slack allows in one group" do
    stub_apps(*(1..101).map { |number| "App#{number}" })
    stub_slack("views.update")

    post_payload(platform_chosen("lk"))

    groups = element(sent_view("views.update"), "service_lk")["option_groups"]
    assert_equal [ 100, 1 ], groups.map { |group| group["options"].size }
  end

  test "explains when the apps cannot be loaded" do
    stub_request(:get, "#{LK}/apps").to_timeout
    stub_slack("views.update")

    post_payload(platform_chosen("lk"))

    view = sent_view("views.update")
    assert_nil element(view, "service_lk")
    assert_includes view.to_json, "Could not load the apps of Jam LK"
  end

  test "the shortcut works on a message that is only an image" do
    stub_slack("views.open")

    post_payload(shortcut(message: { ts: "1.1", files: [ { id: "F1", mimetype: "image/png" } ] }))

    assert_response :ok
    assert_equal "1.1", JSON.parse(sent_view("views.open")["private_metadata"])["thread_ts"]
  end

  test "a shortcut used inside a thread replies in that thread" do
    stub_slack("views.open")

    post_payload(shortcut(message: { ts: "2.2", thread_ts: "1.1", text: "" }))

    assert_requested(:post, "https://slack.com/api/views.open") do |request|
      JSON.parse(JSON.parse(request.body)["view"]["private_metadata"])["thread_ts"] == "1.1"
    end
  end

  test "the shortcut shows a notice in other channels" do
    stub_slack("views.open")

    post_payload(shortcut(channel: "C_OTHER"))

    assert_requested(:post, "https://slack.com/api/views.open") do |request|
      !JSON.parse(request.body)["view"].key?("callback_id")
    end
  end

  test "a valid form closes and starts the unsubscribe" do
    post_payload(submission)

    assert_response :ok
    assert_empty response.body
    assert_equal(
      [ { "platform" => "lk", "short_code" => nil, "apps" => [ { "code" => "content", "name" => "Content" } ],
          "phone" => "0710000002", "user" => "U1", "channel" => "C_QA", "thread_ts" => "1.1" } ],
      UnsubscribeJob.jobs.first["args"]
    )
  end

  test "a short code starts the unsubscribe for all of its apps" do
    post_payload(submission(platform: "tamaituk_troika", phone: "353249262292", service: "27224"))

    assert_empty response.body
    args = UnsubscribeJob.jobs.sole["args"].first
    assert_equal "27224", args["short_code"]
    assert_equal [ { "code" => "troika_bookverse", "name" => "Bookverse" },
                   { "code" => "troika_dramaverse", "name" => "Dramaverse" } ], args["apps"]
  end

  test "an invalid number shows an error under the field and starts nothing" do
    { "lk" => "12345", "tamaituk_punch" => "0712 345", "tamaituk_jam" => "" }.each do |platform, phone|
      post_payload(submission(platform:, phone:))

      body = JSON.parse(response.body)
      assert_equal "errors", body["response_action"]
      assert_equal %w[phone], body["errors"].keys
    end
    assert_empty UnsubscribeJob.jobs
  end

  test "refuses a service that was shown for another platform" do
    post_payload(submission(platform: "tamaituk_punch", phone: "353249262292", service: "27224", service_platform: "tamaituk_troika"))

    assert_equal %w[platform], JSON.parse(response.body)["errors"].keys
    assert_empty UnsubscribeJob.jobs
  end

  test "accepts every way people write a number" do
    [ "0712345678", "712345678", "94712345678", "+94 71 234 5678", "071-234-5678" ].each do |phone|
      post_payload(submission(phone:))
      assert_empty response.body, phone
    end
  end
end
