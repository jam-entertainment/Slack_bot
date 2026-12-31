Rails.application.routes.draw do
  # Health check for the server or load balancer
  get "up" => "rails/health#show", as: :rails_health_check

  # The one URL Slack calls ("Interactivity Request URL")
  post "slack/interactions", to: "slack/interactions#create"
end
