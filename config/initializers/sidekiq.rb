# Uses its own Redis database so it can never pick up, or lose jobs to, another app's Sidekiq.
redis = { url: ENV.fetch("REDIS_URL", "redis://localhost:6379/5") }

Sidekiq.configure_server { |config| config.redis = redis }
Sidekiq.configure_client { |config| config.redis = redis }
