require "test_helper"

class RequestVerifierTest < ActiveSupport::TestCase
  # The example from Slack's documentation
  SECRET = "8f742231b10e8888abcd99yyyzzz85a5"
  TIMESTAMP = "1531420618"
  BODY = "token=xyzz0WbapA4vBCDEFasx0q6G&team_id=T1DC2JH3J&team_domain=testteamnow&channel_id=G8PSS9T3V&" \
         "channel_name=foobar&user_id=U2CERLKJA&user_name=roadrunner&command=%2Fwebhook-collect&text=&" \
         "response_url=https%3A%2F%2Fhooks.slack.com%2Fcommands%2FT1DC2JH3J%2F397700885554%2F96rGlfmibIGlgcZRskXaIFfN&" \
         "trigger_id=398738663015.47445629121.803a0bc887a14d10d2c447fce8b6703c"
  SIGNATURE = "v0=a2114d57b48eac39b9ad189dd8316235a7b4a8d21a10bd27519666489c69b503"

  def valid?(**changes)
    Slack::RequestVerifier.valid?(
      timestamp: TIMESTAMP, signature: SIGNATURE, body: BODY, secret: SECRET, now: TIMESTAMP.to_i, **changes
    )
  end

  test "accepts a request signed by Slack" do
    assert valid?
  end

  test "rejects changed, unsigned and old requests" do
    assert_not valid?(body: "#{BODY}x")
    assert_not valid?(signature: nil)
    assert_not valid?(timestamp: nil)
    assert_not valid?(secret: nil)
    assert_not valid?(now: TIMESTAMP.to_i + 301)
  end
end
