#
# A billing platform the bot can call. The list comes from config/platforms.yml; URLs and logins come from
# environment variables, so no secret is ever stored in the code.
#
class Platform
  # One choice in the form. Usually one app, but several when they share a short code.
  Service = Data.define(:code, :label)

  attr_reader :code, :name, :network_name, :phone_example

  def self.all
    Rails.application.config_for(:platforms).map { |code, settings| new(code.to_s, settings) }
  end

  def self.find(code)
    all.find { |platform| platform.code == code }
  end

  def initialize(code, settings)
    @code = code
    @name = settings[:name]
    @network_name = settings[:network_name]
    @phone_format = Regexp.new(settings[:phone_format])
    @phone_example = settings[:phone_example]
    @blacklists = settings[:blacklists]
    @services = settings[:services] || []
  end

  def url
    setting("URL")&.chomp("/")
  end

  def email
    setting("EMAIL")
  end

  def password
    setting("PASSWORD")
  end

  # @return [Array<Service>] Empty if they could not be loaded
  def services
    return BillingPlatform::AppList.for(self).map { |app| Service.new(code: app.code, label: app.name) } if @services.empty?

    apps_by_short_code.map do |short_code, apps|
      Service.new(code: short_code, label: "#{short_code} – #{apps.map(&:name).join(' + ')}")
    end
  end

  # @return [Hash{String => Array<BillingPlatform::App>}] Empty if the platform does not use short codes
  def apps_by_short_code
    @services.group_by { |service| service[:short_code] }.transform_values do |services|
      services.map { |service| BillingPlatform::App.new(code: service[:app], name: service[:name]) }
    end
  end

  # Does unsubscribing also blacklist the customer?
  def blacklists?
    @blacklists.present?
  end

  def valid_phone?(phone)
    phone.match?(@phone_format)
  end

  private

  def setting(name)
    ENV["#{code.upcase}_#{name}"].presence
  end
end
