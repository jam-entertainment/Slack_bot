module BillingPlatform
  #
  # Remembers each platform's apps for a few minutes, because Slack waits only 3 seconds for the form to open.
  #
  class AppList
    KEEP_FOR = 5.minutes
    # How long to use the old list before asking a platform that did not answer again
    RETRY_AFTER = 1.minute

    Entry = Data.define(:apps, :expires_at)

    @entries = Concurrent::Map.new

    class << self
      #
      # @param [Platform] platform
      #
      # @return [Array<App>] The apps, or the last known ones if the platform does not answer. Empty if there
      #   are none.
      #
      def for(platform)
        entry = @entries[platform.code]
        return entry.apps if entry && entry.expires_at.future?

        remember(platform, Client.new(platform).apps, KEEP_FOR)
      rescue Client::Error => e
        Rails.logger.error "BillingPlatform::AppList: #{e.message}"
        entry ? remember(platform, entry.apps, RETRY_AFTER) : []
      end

      def clear
        @entries.clear
      end

      private

      def remember(platform, apps, duration)
        @entries[platform.code] = Entry.new(apps:, expires_at: duration.from_now) if apps.any?
        apps
      end
    end
  end
end
