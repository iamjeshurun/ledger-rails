class SettlementImportJob < ActiveJob::Base
  queue_as :default

  def perform(rows)
    Settlement.import(rows)
  end
end
