require "csv"

# M2: import the bank and processor feeds, post exact matches, queue everything else with a reason.
module Settlement
  FIELDS = %w[external_id reference kind amount_cents value_date reverses].freeze

  module_function

  def lock(key)
    conn = ActiveRecord::Base.connection
    conn.execute("SELECT pg_advisory_xact_lock(hashtextextended(#{conn.quote(key)}, 0))")
  end

  def read_files(bank:, processor:)
    records = JSON.parse(File.read(processor))
    raise ArgumentError, "processor feed must be an array" unless records.is_a?(Array)
    CSV.read(bank, headers: true).map { |r| ["bank", r.to_h] } +
      records.map { |r| ["processor", r] }
  end

  # rows: [[feed, raw_hash], ...]. Idempotent: replaying identical rows changes nothing.
  # A replayed (feed, external_id) with different content aborts the whole import.
  def import(rows)
    refs = rows.map { |_, raw| raw["reference"].to_s }.uniq.sort
    ActiveRecord::Base.transaction do
      refs.each { |ref| lock("feed/#{ref}") }
      rows.each { |feed, raw| store(feed, raw) }
      refs.each { |ref| reconcile(ref) }
    end
    summary(refs)
  end

  def store(feed, raw)
    attrs = normalize(raw)
    existing = FeedRecord.find_by(feed: feed, external_id: attrs["external_id"])
    return existing if existing && existing.raw == raw
    raise ArgumentError, "conflicting replay #{feed}/#{attrs['external_id']}" if existing
    FeedRecord.create!(attrs.merge("feed" => feed, "raw" => raw))
  end

  def normalize(raw)
    raise ArgumentError, "unexpected fields" unless raw.is_a?(Hash) && raw.keys.sort == FIELDS.sort
    r = raw.slice(*FIELDS)
    raise ArgumentError, "missing identifier" if %w[external_id reference].any? { |k| r[k].to_s.empty? }
    raise ArgumentError, "invalid kind" unless %w[settlement reversal].include?(r["kind"])
    raise ArgumentError, "invalid cents" unless /\A[1-9]\d*\z/.match?(r["amount_cents"].to_s)
    r["amount_cents"] = Integer(r["amount_cents"].to_s, 10)
    r["value_date"] = Date.iso8601(r["value_date"].to_s)
    r["reverses"] = r["reverses"].presence
    raise ArgumentError, "reversal must name its original" unless (r["kind"] == "reversal") == !r["reverses"].nil?
    r
  rescue Date::Error
    raise ArgumentError, "invalid value_date"
  end

  def unmatched(ref)
    FeedRecord.where(reference: ref).where.missing(:match).order(:feed, :external_id).to_a
  end

  def posted?(ref)
    Match.joins(:feed_record).where(feed_records: {reference: ref}).where.not(operation_id: nil).exists?
  end

  def reason(rows)
    return "duplicate" if posted?(rows.first.reference) || rows.group_by(&:feed).values.any? { |v| v.size > 1 }
    return "missing counterpart" unless rows.size == 2
    return "source mismatch" unless rows.map { |r| [r.kind, r.value_date, r.reverses] }.uniq.one?
    return "partial settlement" unless rows.map(&:amount_cents).uniq.one?
    rows.first.kind == "reversal" ? "reversal" : "exact"
  end

  def reconcile(ref)
    rows = unmatched(ref)
    return if rows.empty?
    why = reason(rows)
    if why == "exact"
      op = post(rows)
      rows.each { |r| Match.create!(feed_record: r, operation_id: op.operation_id, status: "auto", reason: "exact match") }
    else
      rows.each { |r| Match.create!(feed_record: r, status: "review", reason: why) }
    end
  end

  # Settlement: debit CASH, credit CLEARING. A reversal swaps the directions.
  def post(rows)
    r = rows.first
    cash = r.kind == "reversal" ? "credit" : "debit"
    clearing = cash == "debit" ? "credit" : "debit"
    body = {
      "operation_id" => LedgerPosting.operation_id_for("#{r.kind}/#{r.reference}"),
      "currency" => "USD",
      "effective_date" => r.value_date.iso8601,
      "entries" => [
        {"account" => "CASH", "direction" => cash, "amount_cents" => r.amount_cents},
        {"account" => "CLEARING", "direction" => clearing, "amount_cents" => r.amount_cents}
      ]
    }
    LedgerPosting.post!(PostingRequest.new(body)).operation
  end

  def queue
    Match.open_reviews.includes(:feed_record).group_by { |m| m.feed_record.reference }.sort.map do |ref, ms|
      {reference: ref, reason: ms.first.reason, sources: ms.map { |m| m.feed_record.source }.sort}
    end
  end

  def decide(matches, attrs)
    now = Time.current
    matches.each { |m| m.update!(attrs.merge(decided_at: now)) }
  end

  # Reviewer actions on an open reference: "reject" (all of it, or one source such as "bank/B03";
  # a remaining exact pair is then posted) and "approve-reversal".
  def review(reference:, action:, actor:, note:, source: nil)
    raise ArgumentError, "actor and note required" if [actor, note].any? { |s| s.to_s.strip.empty? }
    ActiveRecord::Base.transaction do
      lock("feed/#{reference}")
      open = Match.open_reviews.includes(:feed_record).joins(:feed_record)
        .where(feed_records: {reference: reference}).order("feed_records.feed, feed_records.external_id").to_a
      raise ArgumentError, "nothing to review for #{reference}" if open.empty?
      case action
      when "reject"
        chosen = source ? open.select { |m| m.feed_record.source == source } : open
        raise ArgumentError, "unknown source #{source}" if chosen.empty?
        decide(chosen, status: "rejected", actor: actor, note: note)
        rest = open - chosen
        if rest.any? && reason(rest.map(&:feed_record)) == "exact"
          op = post(rest.map(&:feed_record))
          decide(rest, operation_id: op.operation_id, actor: actor, note: "remaining exact pair after review: #{note}")
        end
      when "approve-reversal"
        rows = open.map(&:feed_record)
        raise ArgumentError, "expected a matched reversal" unless open.map(&:reason).uniq == ["reversal"] && reason(rows) == "reversal"
        original = rows.first.reverses
        lock("reverse/#{original}")
        first = Match.joins(:feed_record).where(feed_records: {reference: original}).where.not(operation_id: nil).first
        raise ArgumentError, "original #{original} is not posted" unless first
        debit = Entry.find_by!(operation_id: first.operation_id, account: "CASH", direction: "debit")
        raise ArgumentError, "reversal amount differs from original" unless debit.amount_cents == rows.first.amount_cents
        already = Match.joins(:feed_record).where(feed_records: {reverses: original}).where.not(operation_id: nil).exists?
        raise ArgumentError, "original #{original} already reversed" if already
        op = post(rows)
        decide(open, operation_id: op.operation_id, actor: actor, note: note)
      else
        raise ArgumentError, "unknown action #{action}"
      end
    end
  end

  def summary(refs)
    records = FeedRecord.where(reference: refs)
    matches = Match.joins(:feed_record).where(feed_records: {reference: refs})
    {
      "records" => records.count,
      "auto_records" => matches.where(status: "auto").count,
      "auto_operations" => matches.where(status: "auto").distinct.count(:operation_id),
      "review_records" => matches.open_reviews.count,
      "review_reasons" => matches.open_reviews.group(:reason).count.sort.to_h,
      "approved_records" => matches.where(status: "review").where.not(actor: nil).count,
      "rejected_records" => matches.where(status: "rejected").count,
      "unexplained" => records.where.missing(:match).count
    }
  end
end
