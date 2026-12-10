require_relative "boot"

require "rails"
require "active_record/railtie"
require "action_controller/railtie"

Bundler.require(*Rails.groups)

module LedgerRails
  class Application < Rails::Application
    config.load_defaults 8.0
    config.api_only = true
    config.secret_key_base = ENV.fetch("SECRET_KEY_BASE") { SecureRandom.hex(64) }

    # Balance, sealing and immutability live in PostgreSQL triggers that schema.rb cannot express.
    # Migrations are the source of truth; no schema dump is generated.
    config.active_record.schema_format = :sql
    config.active_record.dump_schema_after_migration = false
  end
end
