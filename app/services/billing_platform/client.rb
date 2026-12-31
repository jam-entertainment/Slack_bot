module BillingPlatform
  #
  # Calls a billing platform's support endpoints, logged in as the bot's admin user (HTTP Basic auth):
  #
  #   GET  /v1/support/apps         the apps to choose from (only platforms without short codes)
  #   POST /v1/support/unsubscribe  unsubscribe a customer from an app. All but LK also blacklist the customer.
  #
  class Client
    # The request failed before anything could change.
    class Error < StandardError; end

    # The unsubscribe was sent but not clearly answered, so it may or may not have happened.
    class UncertainError < Error; end

    # status is :unsubscribed, :customer_not_found, :never_subscribed, :not_active, :only_active_elsewhere or
    # :still_active
    #
    # An unsubscribed result has the packages (LK) or the details (the others). reason says why a customer is still
    # active, if the platform knows. active_elsewhere has the names of packages that are still active through mSpace,
    # which the platform does not unsubscribe for the bot (LK).
    Result = Data.define(:status, :packages, :details, :reason, :active_elsewhere) do
      def initialize(status:, packages: [], details: nil, reason: nil, active_elsewhere: []) = super
    end

    # network_accepted and network_answer are nil if the platform does not know the network's answer
    Package = Data.define(:name, :network_accepted, :network_answer)

    # The dates are nil if there are none. already_unsubscribed is true if there was nothing left to unsubscribe.
    Details = Data.define(:subscribed_at, :unsubscribed_at, :billed, :blacklisted, :already_unsubscribed)

    # Response codes shared by all billing platforms
    SUCCESS = 1000
    ONLY_ACTIVE_ELSEWHERE = 1007
    CUSTOMER_NOT_FOUND = 1008
    NO_ACTIVE_SUBSCRIPTION = 1012
    APP_NOT_SET_UP = 1014
    UNKNOWN_APP = 1015
    NOT_UNSUBSCRIBED = 1016
    NEVER_SUBSCRIBED = 1025

    # Loading the apps must leave time to open the form within Slack's 3 seconds
    APPS_TIMEOUTS = { open_timeout: 0.5, read_timeout: 1.5 }.freeze
    # The platform waits for the network and the app before it answers, which can be slow
    UNSUBSCRIBE_TIMEOUTS = { open_timeout: 10, read_timeout: 90 }.freeze

    # Failures to connect, i.e. the platform never got the request
    NOT_SENT_ERRORS = [ RestClient::Exceptions::OpenTimeout, SocketError, Errno::ECONNREFUSED, Errno::EHOSTUNREACH,
                        Errno::ENETUNREACH, OpenSSL::SSL::SSLError ].freeze

    # @param [Platform] platform
    def initialize(platform)
      @platform = platform
    end

    # @return [Array<App>]
    def apps
      body = request(:get, "apps", **APPS_TIMEOUTS)
      raise Error, "#{@platform.name} could not list its apps (#{describe(body)})" unless body["code"] == SUCCESS

      body["apps"].map { |app| App.new(code: app["code"], name: app["name"]) }
    end

    #
    # @param [String] app_code The app to unsubscribe from
    # @param [String] phone The customer's phone number or MSISDN ID
    # @param [String] requested_by Who asked, saved in the platform's request log
    #
    # @return [Result]
    #
    def unsubscribe(app_code:, phone:, requested_by:)
      body = request(:post, "unsubscribe", { msisdn: phone, app: app_code, requested_by: }, **UNSUBSCRIBE_TIMEOUTS)

      case body["code"]
      when SUCCESS
        Result.new(status: :unsubscribed, packages: packages(body), details: details(body),
                   active_elsewhere: Array(body["active_elsewhere"]))
      when ONLY_ACTIVE_ELSEWHERE
        Result.new(status: :only_active_elsewhere, active_elsewhere: Array(body["active_elsewhere"]))
      when CUSTOMER_NOT_FOUND then Result.new(status: :customer_not_found)
      when NEVER_SUBSCRIBED then Result.new(status: :never_subscribed)
      when NO_ACTIVE_SUBSCRIPTION then Result.new(status: :not_active)
      when NOT_UNSUBSCRIBED then Result.new(status: :still_active, reason: body["reason"])
      when APP_NOT_SET_UP
        raise Error, "This app is not set up on #{@platform.name} to unsubscribe from #{@platform.network_name}. " \
                     "Trying again will not help until that is fixed."
      when UNKNOWN_APP then raise Error, "#{@platform.name} does not know this app"
      else raise UncertainError, "#{@platform.name} answered #{describe(body)}"
      end
    end

    private

    def request(method, path, params = nil, **timeouts)
      if [ @platform.url, @platform.email, @platform.password ].any?(&:nil?)
        raise Error, "The URL or login for #{@platform.name} is not set on the bot"
      end

      response = RestClient::Request.execute(
        method:, url: "#{@platform.url}/v1/support/#{path}", payload: params,
        user: @platform.email, password: @platform.password, headers: { accept: :json }, **timeouts
      )
      JSON.parse(response.body)
    rescue RestClient::Unauthorized
      raise Error, "#{@platform.name} did not accept the bot's login"
    rescue RestClient::Forbidden
      raise Error, "The bot's user on #{@platform.name} is not allowed to do this"
    rescue RestClient::NotFound
      raise Error, "#{@platform.name} does not have the support endpoints yet"
    rescue RestClient::BadRequest => e
      # The platform explains these with a code in the body
      parse_error(e.response)
    rescue *NOT_SENT_ERRORS => e
      raise Error, "#{@platform.name} could not be reached (#{e.class.name.demodulize})"
    rescue JSON::ParserError
      raise UncertainError, "#{@platform.name} sent an unreadable answer"
    rescue RestClient::Exception, SystemCallError => e
      raise UncertainError, "#{@platform.name} did not answer properly (#{e.message})"
    end

    def parse_error(response)
      JSON.parse(response.body)
    rescue JSON::ParserError
      raise UncertainError, "#{@platform.name} sent an unreadable answer"
    end

    def packages(body)
      Array(body["packages"]).map do |package|
        Package.new(name: package["name"], network_accepted: package["network_accepted"],
                    network_answer: package["network_answer"])
      end
    end

    def details(body)
      return unless body.key?("blacklisted")

      Details.new(**body.slice("subscribed_at", "unsubscribed_at", "billed", "blacklisted").symbolize_keys,
                  already_unsubscribed: body["already_unsubscribed"])
    end

    def describe(body)
      [ body["code"], body["message"] ].compact.join(": ")
    end
  end
end
