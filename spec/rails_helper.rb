ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rspec/rails"

# Ledger rows are immutable by design (triggers reject DELETE), so examples run without
# transactional rollback and use fresh operation IDs. Deferred constraints must reach COMMIT.
module ContractFixtures
  def self.data
    @data ||= JSON.parse(Rails.root.join("contract/fixtures/operations.json").read)
  end

  def fixture_request(name, operation_id)
    vector = ContractFixtures.data["vectors"].find { |v| v["name"] == name }
    body = vector ? vector["request"] : ContractFixtures.data["invalid"].fetch(name)
    body.merge("operation_id" => operation_id)
  end
end

RSpec.configure do |config|
  config.use_transactional_fixtures = false
  config.infer_spec_type_from_file_location!
  config.include ContractFixtures
  config.disable_monkey_patching!
  config.order = :random
end
