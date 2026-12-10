require "digest"

# Validates a POST /api/operations body against contract v1 and computes its canonical digest.
# Raises ArgumentError for any invalid request.
class PostingRequest
  UUID = /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/
  ACCOUNT = /\A[A-Za-z0-9_-]{1,64}\z/
  MAX_CENTS = 2**63 - 1

  attr_reader :operation_id, :effective_date, :entries, :lines, :digest

  def self.parse(raw)
    new(JSON.parse(raw))
  rescue JSON::ParserError
    raise ArgumentError, "malformed JSON"
  end

  def initialize(body)
    raise ArgumentError unless body.is_a?(Hash) && body.keys.sort == %w[currency effective_date entries operation_id]
    @operation_id, @effective_date, @entries = body.values_at("operation_id", "effective_date", "entries")
    raise ArgumentError unless @operation_id.is_a?(String) && UUID.match?(@operation_id) && body["currency"] == "USD"
    raise ArgumentError unless @effective_date.is_a?(String) && /\A\d{4}-\d\d-\d\d\z/.match?(@effective_date) &&
      Date.iso8601(@effective_date).year.positive?
    raise ArgumentError unless @entries.is_a?(Array) && @entries.size >= 2
    @lines = @entries.map do |entry|
      raise ArgumentError unless entry.is_a?(Hash) && entry.keys.sort == %w[account amount_cents direction]
      account, direction, amount = entry.values_at("account", "direction", "amount_cents")
      raise ArgumentError unless account.is_a?(String) && ACCOUNT.match?(account)
      raise ArgumentError unless %w[debit credit].include?(direction) && amount.is_a?(Integer) && amount.between?(1, MAX_CENTS)
      [account, direction, amount]
    end.sort
    raise ArgumentError unless @lines.sum { |_, d, n| d == "debit" ? n : -n }.zero?
    @digest = Digest::SHA256.hexdigest(canonical)
  end

  def canonical
    JSON.generate(["USD", effective_date, lines])
  end

  def account_codes
    lines.map(&:first).uniq
  end
end
