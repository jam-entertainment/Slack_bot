#
# Unsubscribes the customer on the billing platform, then replies in the Slack thread. Apps that share a short code
# are done one after the other, and each gets its own reply.
#
# Never retried automatically (retry: false): the person who asked sees the problem and decides.
#
class UnsubscribeJob
  include Sidekiq::Job

  sidekiq_options queue: "slack_bot", retry: false

  # @param [Hash] args "platform", "short_code" (nil if not used), "apps" (each with "code" and "name"), "phone",
  #   "user", "channel" and "thread_ts"
  def perform(args)
    @args = args
    @platform = Platform.find(args["platform"])

    args["apps"].each do |app|
      @app = app
      reply(result_text)
    end
  end

  private

  def result_text
    result = BillingPlatform::Client.new(@platform).unsubscribe(
      app_code: @app["code"], phone: @args["phone"], requested_by: "slack:#{@args['user']}"
    )

    case result.status
    when :unsubscribed
      result.details ? details_text(result.details) : packages_text(result.packages, result.active_elsewhere)
    when :customer_not_found
      message(":warning: *Customer not found*", "Nothing was changed.")
    when :never_subscribed
      message(":information_source: *No subscription found in this app*", "Nothing was changed.")
    when :not_active
      message(":information_source: *No active subscription in this app*", "Nothing was changed.")
    when :only_active_elsewhere
      message(":warning: *Still active through mSpace*", *active_elsewhere_lines(result.active_elsewhere),
              "Nothing was changed.")
    when :still_active
      still_active_text(result.reason)
    end
  rescue BillingPlatform::Client::UncertainError => e
    message(":x: *Not confirmed*", escape(e.message), "Check this customer in the admin before trying again.")
  rescue BillingPlatform::Client::Error => e
    message(":x: *Failed*", escape(e.message), "Nothing was changed.")
  end

  # The reply the QA team expects for Tamaituk and Kenya requests
  def details_text(details)
    <<~TEXT.strip
      MSISDN- #{@args['phone']}
      SERVICE- #{service_name}
      1. Subscription / Unsubscription date
      #{details.subscribed_at || '-'}/ #{details.unsubscribed_at || '-'}
      2. In case not unsubscribed please remove from service
      #{details.already_unsubscribed ? 'Already unsubscribed' : 'Done'}
      3. Check how much has been billed to date for this service
      #{escape(details.billed)}
      4. Blacklist from service
      #{details.blacklisted ? 'Done' : 'Not done'}
    TEXT
  end

  def packages_text(packages, active_elsewhere)
    message(":white_check_mark: *Unsubscribed*", *packages.flat_map { |package| package_lines(package) },
            *active_elsewhere_lines(active_elsewhere))
  end

  def active_elsewhere_lines(names)
    return [] if names.empty?

    [ ":warning: Still active through mSpace: #{escape(names.join(', '))}. The customer can still be charged. " \
      "Unsubscribe this in the admin." ]
  end

  def package_lines(package)
    network = @platform.network_name
    lines = [ "Package: #{escape(package.name)}" ]
    lines << "#{network}: #{escape(package.network_answer)}" if package.network_answer
    # The network rejected the request or could not be reached. LK unsubscribes on its side either way.
    if package.network_accepted == false
      lines << ":warning: #{network} did not confirm the request. The customer is unsubscribed on our side only."
    end
    lines
  end

  def still_active_text(reason)
    if reason && !@platform.blacklists?
      message(":x: *Not unsubscribed yet*", "#{@platform.network_name}: #{escape(reason)}",
              "The customer is still active. #{retry_text}")
    elsif reason
      message(":x: *Not done*", "#{@platform.network_name}: #{escape(reason)}",
              "The customer is still active in this app, so the blacklist step was skipped. " \
              "Request it again in a minute. If the answer stays the same, check this customer in the admin.")
    else
      message(":x: *Not unsubscribed yet*", "#{@platform.network_name} is not responding, so the customer is still active.",
              retry_text)
    end
  end

  def retry_text
    "#{@platform.name} tries again in the next few seconds. Check this customer in the admin, and " \
      "request it again if still active."
  end

  def message(title, *details)
    [
      "#{title} · #{escape(@platform.name)}",
      "Phone: #{@args['phone']}",
      "App: #{service_name}",
      *details,
      "Requested by: <@#{@args['user']}>"
    ].join("\n")
  end

  # E.g. "22979 (Book Beats)", or only the name on platforms without short codes
  def service_name
    name = escape(@app["name"])
    @args["short_code"] ? "#{@args['short_code']} (#{name})" : name
  end

  def reply(text)
    sent = Slack::WebApi.new.post_reply(channel: @args["channel"], thread_ts: @args["thread_ts"], text:)
    return if sent

    # The result would otherwise be lost. The customer's number stays out of the log.
    result = text.gsub(@args["phone"], "[number]").lines(chomp: true).first(3).join(", ")
    logger.error "UnsubscribeJob: could not reply in Slack thread #{@args['thread_ts']}: #{result}"
  end

  # Slack gives these characters a special meaning
  def escape(text)
    text.to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
  end
end
