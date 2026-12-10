Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = false
  config.consider_all_requests_local = true
  # The Java integration stack reaches the ledger by its Compose service name.
  config.hosts << "ledger"
end
