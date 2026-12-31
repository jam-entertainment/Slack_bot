module Slack
  #
  # Checks that a request really came from Slack, using the Slack app's signing secret.
  # See https://api.slack.com/authentication/verifying-requests-from-slack
  #
  # Slack signs "v0:<timestamp>:<raw body>" with HMAC-SHA256. Requests older than 5 minutes are rejected so
  # a captured request cannot be sent again later.
  #
  class RequestVerifier
    MAX_AGE_SECONDS = 5 * 60

    def self.valid?(timestamp:, signature:, body:, secret: ENV["SLACK_SIGNING_SECRET"], now: Time.now.to_i)
      return false if secret.blank? || signature.blank?
      return false unless timestamp.to_s.match?(/\A\d+\z/)
      return false if (now - timestamp.to_i).abs > MAX_AGE_SECONDS

      expected = "v0=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "v0:#{timestamp}:#{body}")}"
      ActiveSupport::SecurityUtils.secure_compare(expected, signature)
    end
  end
end
