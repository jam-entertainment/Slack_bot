require "test_helper"

class UnsubscribeJobTest < ActiveSupport::TestCase
  THREAD = { "user" => "U1", "channel" => "C_QA", "thread_ts" => "1.1" }.freeze
  ARGS = { "platform" => "lk", "short_code" => nil, "apps" => [ { "code" => "content", "name" => "Content" } ],
           "phone" => "0710000002", **THREAD }.freeze
  PUNCH_ARGS = { "platform" => "tamaituk_punch", "short_code" => "22979",
                 "apps" => [ { "code" => "punch_book_beats", "name" => "Book Beats" } ],
                 "phone" => "353249262292", **THREAD }.freeze
  TROIKA_ARGS = { "platform" => "tamaituk_troika", "short_code" => "27224",
                  "apps" => [ { "code" => "troika_bookverse", "name" => "Bookverse" },
                              { "code" => "troika_dramaverse", "name" => "Dramaverse" } ],
                  "phone" => "353249262292", **THREAD }.freeze

  setup { stub_slack("chat.postMessage") }

  def run_job(args = ARGS)
    UnsubscribeJob.new.perform(args)
  end

  def details(**changes)
    { code: 1000, subscribed_at: "2026-07-08 21:53:15 +0300", unsubscribed_at: "2026-09-18 07:04:36 +0300",
      billed: "KSh30", blacklisted: true, **changes }
  end

  # The texts posted in Slack, in order
  def replies
    texts = []
    WebMock::RequestRegistry.instance.requested_signatures.each do |request, _count|
      texts << JSON.parse(request.body)["text"] if request.uri.to_s.include?("chat.postMessage")
    end
    texts
  end

  def assert_reply(*parts, without: [])
    assert_requested(:post, "https://slack.com/api/chat.postMessage", times: 1) do |request|
      body = JSON.parse(request.body)
      body["channel"] == "C_QA" && body["thread_ts"] == "1.1" && parts.all? { |part| body["text"].include?(part) } &&
        Array(without).none? { |part| body["text"].include?(part) }
    end
  end

  def package(**answer)
    { name: "Content Monthly Mobitel", **answer }
  end

  test "unsubscribes with one request and replies with the package and Mobitel's answer" do
    request = stub_unsubscribe(
      code: 1000, packages: [ package(network_accepted: true, network_answer: "Successfully updated (1111)") ]
    )

    run_job

    assert_requested(request.with(body: { msisdn: "0710000002", app: "content", requested_by: "slack:U1" }), times: 1)
    assert_reply("*Unsubscribed* · Jam LK", "Phone: 0710000002", "App: Content", "Package: Content Monthly Mobitel",
                 "Mobitel: Successfully updated (1111)", "<@U1>", without: "did not confirm")
  end

  test "warns when Mobitel rejected the request" do
    stub_unsubscribe(
      code: 1000, packages: [ package(network_accepted: false, network_answer: "Incorrect parameter (0033)") ]
    )

    run_job

    assert_reply("*Unsubscribed*", "Mobitel: Incorrect parameter (0033)", "Mobitel did not confirm the request",
                 "on our side only")
  end

  test "warns when Mobitel could not be reached and the customer is only unsubscribed on our side" do
    stub_unsubscribe(
      code: 1000, packages: [ package(network_accepted: false, network_answer: "No valid answer") ], active_elsewhere: []
    )

    run_job

    assert_reply("*Unsubscribed*", "Mobitel: No valid answer", "Mobitel did not confirm the request", "on our side only",
                 without: "mSpace")
  end

  test "leaves Mobitel's answer out when it is not known" do
    stub_unsubscribe(code: 1000, packages: [ package ])

    run_job

    assert_reply("*Unsubscribed*", without: "Mobitel: ")
  end

  test "customer not found" do
    stub_unsubscribe(status: 400, code: 1008)

    run_job

    assert_reply("Customer not found", "Nothing was changed")
  end

  test "no active subscription" do
    stub_unsubscribe(status: 400, code: 1012)

    run_job

    assert_reply("No active subscription", "Nothing was changed")
  end

  test "Mobitel is not responding" do
    stub_unsubscribe(status: 400, code: 1016)

    run_job

    assert_reply("*Not unsubscribed yet*", "Mobitel is not responding", without: "Nothing was changed")
  end

  test "Mobitel had a system error: shows its answer, without the blacklist step LK does not have" do
    stub_unsubscribe(status: 400, code: 1016, reason: "System error (0000)")

    run_job

    assert_reply("*Not unsubscribed yet*", "Mobitel: System error (0000)", "Jam LK tries again in the next few seconds",
                 without: [ "blacklist", "Nothing was changed" ])
  end

  test "shows the result of each package when one of several is still active" do
    stub_unsubscribe(status: 400, code: 1016,
                     reason: "Content Daily Mobitel: unsubscribed, Content Weekly Mobitel: System error (0000)")

    run_job

    assert_reply("*Not unsubscribed yet*", "Content Daily Mobitel: unsubscribed",
                 "Content Weekly Mobitel: System error (0000)", "still active")
  end

  test "only active through mSpace" do
    stub_unsubscribe(status: 400, code: 1007, active_elsewhere: [ "Content Daily mSpace" ])

    run_job

    assert_reply("*Still active through mSpace*", "Content Daily mSpace", "can still be charged", "Nothing was changed",
                 without: "No active subscription")
  end

  test "unsubscribed, but also active through mSpace" do
    stub_unsubscribe(
      code: 1000, packages: [ package(network_accepted: true, network_answer: "Successfully updated (1111)") ],
      active_elsewhere: [ "Content Daily mSpace" ]
    )

    run_job

    assert_reply("*Unsubscribed*", "Still active through mSpace: Content Daily mSpace", without: "Nothing was changed")
  end

  test "failures before anything could change" do
    {
      ->(stub) { stub.to_return(status: 401, body: { code: 9000 }.to_json) } => "did not accept the bot's login",
      ->(stub) { stub.to_return(status: 403, body: { code: 2003 }.to_json) } => "is not allowed",
      ->(stub) { stub.to_return(status: 404, body: "") } => "does not have the support endpoints",
      ->(stub) { stub.to_return(status: 400, body: { code: 1015 }.to_json) } => "does not know this app",
      ->(stub) { stub.to_return(status: 400, body: { code: 1014 }.to_json) } => "is not set up on Jam LK",
      ->(stub) { stub.to_raise(Errno::ECONNREFUSED) } => "could not be reached"
    }.each do |failure, text|
      WebMock.reset_executed_requests!
      failure.call(stub_request(:post, "#{LK}/unsubscribe"))

      run_job

      assert_reply("*Failed*", text, "Nothing was changed")
    end
  end

  test "never claims nothing changed when the request was sent but not clearly answered" do
    [
      ->(stub) { stub.to_raise(RestClient::Exceptions::ReadTimeout) },
      ->(stub) { stub.to_raise(Errno::ECONNRESET) },
      ->(stub) { stub.to_return(status: 500) },
      ->(stub) { stub.to_return(status: 200, body: "<html>") },
      ->(stub) { stub.to_return(status: 400, body: { code: 9000, message: "An error has occurred" }.to_json) }
    ].each do |failure|
      WebMock.reset_executed_requests!
      failure.call(stub_request(:post, "#{LK}/unsubscribe"))

      run_job

      assert_reply("*Not confirmed*", "Check this customer in the admin", without: "Nothing was changed")
    end
  end

  test "Tamaituk: replies in the QA team's format" do
    request = stub_unsubscribe(PUNCH, **details)

    run_job(PUNCH_ARGS)

    assert_requested(request.with(body: { msisdn: "353249262292", app: "punch_book_beats", requested_by: "slack:U1" }), times: 1)
    assert_equal [ <<~TEXT.strip ], replies
      MSISDN- 353249262292
      SERVICE- 22979 (Book Beats)
      1. Subscription / Unsubscription date
      2026-07-08 21:53:15 +0300/ 2026-09-18 07:04:36 +0300
      2. In case not unsubscribed please remove from service
      Done
      3. Check how much has been billed to date for this service
      KSh30
      4. Blacklist from service
      Done
    TEXT
  end

  test "Tamaituk and Kenya: says when the customer was already unsubscribed" do
    stub_unsubscribe(PUNCH, **details(already_unsubscribed: true))

    run_job(PUNCH_ARGS)

    assert_reply("2. In case not unsubscribed please remove from service\nAlready unsubscribed\n3. ",
                 "2026-07-08 21:53:15 +0300/ 2026-09-18 07:04:36 +0300", "4. Blacklist from service\nDone")
  end

  test "Tamaituk: one reply for each app of the short code, even if one fails" do
    stub_request(:post, "#{TROIKA}/unsubscribe").with(body: hash_including(app: "troika_bookverse"))
                                                .to_return(status: 400, body: { code: 1016, reason: "System failure" }.to_json)
    stub_request(:post, "#{TROIKA}/unsubscribe").with(body: hash_including(app: "troika_dramaverse"))
                                                .to_return(body: details.to_json)

    run_job(TROIKA_ARGS)

    assert_equal 2, replies.size
    assert_match(/Not done.*27224 \(Bookverse\).*Safaricom: System failure.*still active in this app, so the blacklist step was skipped/m, replies.first)
    assert_includes replies.last, "SERVICE- 27224 (Dramaverse)"
  end

  test "Kenya: replies in the same format, with the app's name instead of a short code" do
    stub_unsubscribe(KENYA, **details(subscribed_at: nil))

    run_job({ "platform" => "lilm_kenya", "short_code" => nil, "apps" => [ { "code" => "lilm_games", "name" => "Lilm Games" } ],
              "phone" => "353249262292", **THREAD })

    assert_reply("MSISDN- 353249262292\nSERVICE- Lilm Games\n", "\n-/ 2026-09-18 07:04:36 +0300\n", "KSh30",
                 "4. Blacklist from service\nDone")
  end

  test "Tamaituk: never subscribed to the app" do
    stub_unsubscribe(PUNCH, status: 400, code: 1025)

    run_job(PUNCH_ARGS)

    assert_reply("*No subscription found in this app*", "22979 (Book Beats)", "Nothing was changed")
  end

  test "keeps the customer's number out of the log when Slack does not take the reply" do
    stub_slack("chat.postMessage", ok: false)
    stub_unsubscribe(PUNCH, **details)
    log = StringIO.new

    job = UnsubscribeJob.new
    job.define_singleton_method(:logger) { Logger.new(log) }
    job.perform(PUNCH_ARGS)

    assert_includes log.string, "22979 (Book Beats)"
    assert_not_includes log.string, "353249262292"
  end
end
