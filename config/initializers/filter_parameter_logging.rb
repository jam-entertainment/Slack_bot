# Keep phone numbers, passwords and Slack tokens out of the logs.
# "payload" is the whole Slack request, which contains the phone number.
Rails.application.config.filter_parameters += [ :payload, :password, :token, :msisdn ]
