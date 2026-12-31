module Slack
  #
  # The "Unsubscribe user" form: builds the Slack modal, and reads and checks what was submitted.
  # Preview the modal at https://app.slack.com/block-kit-builder
  #
  # Choosing a platform makes Slack call the bot, which then shows that platform's services.
  #
  class UnsubscribeForm
    CALLBACK_ID = "unsubscribe_form"

    # Slack's limits
    MAX_OPTIONS_PER_GROUP = 100
    MAX_OPTION_LENGTH = 75

    class << self
      #
      # @param [Hash] metadata Kept by Slack and sent back on submit
      # @param [Platform] platform The chosen platform, nil if none is chosen yet
      # @param [String] phone What is already typed in the form
      #
      def view(metadata:, platform: nil, phone: nil)
        {
          type: "modal",
          callback_id: CALLBACK_ID,
          title: plain("Unsubscribe user"),
          submit: plain("Unsubscribe"),
          close: plain("Cancel"),
          private_metadata: metadata.to_json,
          blocks: [
            # dispatch_action: tell the bot as soon as a platform is chosen
            input("platform", "Platform", platform_select(platform)).merge(dispatch_action: true),
            input("phone", "Phone number / MSISDN ID", phone_input(platform, phone)),
            *service_blocks(platform)
          ]
        }
      end

      def notice(text)
        {
          type: "modal",
          title: plain("Unsubscribe user"),
          close: plain("Close"),
          blocks: [ { type: "section", text: plain(text) } ]
        }
      end

      # Each platform has its own block, as Slack keeps the chosen option of a block that stays the same
      def service_block_id(platform)
        "service_#{platform.code}"
      end

      private

      def platform_select(platform)
        select(Platform.all.map { |choice| option(choice.name, choice.code) }, platform&.code)
      end

      def phone_input(platform, phone)
        {
          type: "plain_text_input",
          action_id: "value",
          placeholder: plain("e.g. #{(platform || Platform.all.first).phone_example}"),
          initial_value: phone.presence
        }.compact
      end

      def service_blocks(platform)
        return [ context("Choose a platform to see its services.") ] unless platform

        services = platform.services
        if services.empty?
          return [ context(":warning: Could not load the apps of #{platform.name}. Close this and try again in a moment.") ]
        end

        effect = "Unsubscribes *all* active packages of the service."
        effect += " Also *blacklists* the customer from every app of the platform." if platform.blacklists?

        [ input(service_block_id(platform), "Service", service_select(platform, services)), context(effect) ]
      end

      def service_select(platform, services)
        options = services.map { |service| option(service.label.truncate(MAX_OPTION_LENGTH), service.code) }
        return select(options) if options.size <= MAX_OPTIONS_PER_GROUP

        groups = options.each_slice(MAX_OPTIONS_PER_GROUP).map { |slice| { label: plain(platform.name), options: slice } }
        { type: "static_select", action_id: "value", option_groups: groups }
      end

      def select(options, chosen = nil)
        initial_option = options.find { |option| option[:value] == chosen }
        { type: "static_select", action_id: "value", options:, initial_option: }.compact
      end

      def input(block_id, label, element)
        { type: "input", block_id:, label: plain(label), element: }
      end

      def context(text)
        { type: "context", elements: [ { type: "mrkdwn", text: } ] }
      end

      def option(label, value)
        { text: plain(label), value: }
      end

      def plain(text)
        { type: "plain_text", text: }
      end
    end

    attr_reader :platform, :phone, :metadata

    # @param [Hash] view The "view" part of what Slack sent
    def initialize(view)
      values = view.dig("state", "values") || {}
      @platform = Platform.find(values.dig("platform", "value", "selected_option", "value"))
      @phone = values.dig("phone", "value", "value").to_s.delete(" -")
      @service = values.dig(self.class.service_block_id(@platform), "value", "selected_option") if @platform
      @metadata = JSON.parse(view["private_metadata"].presence || "{}")
    end

    # @return [Hash] The form with the services of the platform that was just chosen
    def updated_view
      self.class.view(metadata:, platform:, phone:)
    end

    # @return [String|nil] The chosen short code, nil if the platform does not use them
    def short_code
      @service["value"] if platform.apps_by_short_code.key?(@service["value"])
    end

    # @return [Array<BillingPlatform::App>] The apps to unsubscribe from
    def apps
      platform.apps_by_short_code[@service["value"]] ||
        [ BillingPlatform::App.new(code: @service["value"], name: @service.dig("text", "text")) ]
    end

    # @return [Hash] Field => message, which Slack shows under the field
    def errors
      return { "platform" => "Choose a platform" } unless platform
      # The services of this platform are not on the screen yet, or could not be loaded
      return { "platform" => "The services of #{platform.name} are not loaded yet. Try again in a moment." } unless @service
      return {} if platform.valid_phone?(phone)

      { "phone" => "Enter a number like #{platform.phone_example}" }
    end
  end
end
