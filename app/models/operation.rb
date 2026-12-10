# Posted operations are sealed in the same transaction as their entries.
# PostgreSQL checks balance at commit and rejects any later change except sealing.
class Operation < ApplicationRecord
  self.primary_key = "operation_id"

  def receipt
    attributes.slice("operation_id", "request_digest", "ledger_seq").merge("status" => "posted")
  end
end
