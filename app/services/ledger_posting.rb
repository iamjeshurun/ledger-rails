require "digest"

# The single write path into the ledger, shared by the HTTP API and feed reconciliation.
class LedgerPosting
  class Conflict < StandardError; end
  Result = Struct.new(:operation, :created)

  # Deterministic UUID (version 8) for system-generated postings, so a replayed import reuses its ID.
  def self.operation_id_for(key)
    b = Digest::SHA256.digest("ledger-rails/#{key}").bytes.first(16)
    b[6] = (b[6] & 0x0f) | 0x80
    b[8] = (b[8] & 0x3f) | 0x80
    h = b.map { |x| format("%02x", x) }.join
    [h[0, 8], h[8, 4], h[12, 4], h[16, 4], h[20, 12]].join("-")
  end

  # Raises ArgumentError for an invalid posting or unknown account, Conflict for a different
  # request under an existing operation ID. Returns the original receipt for an equivalent repeat.
  def self.post!(posting)
    codes = posting.account_codes
    raise ArgumentError, "unknown account" unless Account.where(code: codes).count == codes.length
    op = Operation.transaction(requires_new: true) do
      # Writers hold the period's lock in shared mode until commit, so a "lock" close (M4) waits for
      # every in-flight posting to its period and blocks new ones while it issues.
      PeriodClose.lock_period_shared(posting.effective_date)
      created = Operation.create!(operation_id: posting.operation_id, currency: "USD",
        effective_date: posting.effective_date, request_digest: posting.digest)
      posting.entries.each { |entry| Entry.create!(entry.merge("operation_id" => posting.operation_id)) }
      created.update!(sealed: true)
      created.reload
    end
    Result.new(op, true)
  rescue ActiveRecord::RecordNotUnique
    existing = Operation.find_by!(operation_id: posting.operation_id)
    raise Conflict unless existing.request_digest == posting.digest
    Result.new(existing, false)
  end
end
