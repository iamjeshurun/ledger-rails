# M3: close a period and issue versioned reports.
#
# Issuing reads one REPEATABLE READ snapshot: it takes the operations whose effective date falls in
# the period, renders the report from exactly that membership and persists both in the same
# transaction. v1 is never modified. If operations for the period arrive later (late approvals,
# reversals, API postings), the next issue writes v(n+1), which supersedes v(n) and lists each
# added operation as an adjustment with its source events and the original it corrects.
module PeriodClose
  ACCOUNTS_SQL = "CASE direction WHEN 'debit' THEN amount_cents ELSE -amount_cents END"

  module_function

  def issue!(month)
    ActiveRecord::Base.transaction(isolation: :repeatable_read) do
      period = Period.for_month(month)
      period.lock!
      previous = period.close_reports.last
      members = Operation.where(effective_date: period.starts_on..period.ends_on).pluck(:operation_id).sort
      if previous && previous.member_ids == members
        {issued: false, report: previous}
      else
        version = previous ? previous.version + 1 : 1
        text = render(period, version, members, previous&.member_ids || [])
        report = CloseReport.create!(period: period, version: version, supersedes: previous,
          body: JSON.parse(text), body_text: text, body_sha256: "pending")
        members.each { |id| CloseReportMember.create!(close_report: report, operation_id: id) }
        period.update!(status: "closed") unless period.status == "closed"
        {issued: true, report: report.reload}
      end
    end
  end

  # Deterministic bytes for a report given its membership (and the previous version's membership).
  def render(period, version, members, previous_members)
    added = members - previous_members
    raise ArgumentError, "a revision cannot drop issued operations" unless (previous_members - members).empty?
    body = {
      "period" => period.label,
      "starts_on" => period.starts_on.iso8601,
      "ends_on" => period.ends_on.iso8601,
      "version" => version,
      "supersedes_version" => version > 1 ? version - 1 : nil,
      "operations" => members.size,
      "balances" => balances(members),
      "members" => details(members)
    }
    if version > 1
      before = balances(previous_members)
      body["adjustments"] = details(added).map { |d| d.merge("net" => balances([d["operation_id"]])) }
      body["changes"] = (before.keys | body["balances"].keys).sort.filter_map do |acct|
        from, to = before.fetch(acct, 0), body["balances"].fetch(acct, 0)
        [acct, {"from" => from, "to" => to, "delta" => to - from}] unless from == to
      end.to_h
    end
    canonical(body)
  end

  def balances(ids)
    return {} if ids.empty?
    Entry.where(operation_id: ids).group(:account).sum(Arel.sql(ACCOUNTS_SQL)).transform_values(&:to_i).sort.to_h
  end

  def details(ids)
    ops = Operation.where(operation_id: ids).order(:ledger_seq).to_a
    ops.map do |op|
      matched = Match.includes(:feed_record).where(operation_id: op.operation_id).map(&:feed_record)
      originals = matched.filter_map(&:reverses).uniq.flat_map do |ref|
        Match.joins(:feed_record).where(feed_records: {reference: ref}).where.not(operation_id: nil).distinct.pluck(:operation_id)
      end
      {
        "operation_id" => op.operation_id,
        "ledger_seq" => op.ledger_seq,
        "effective_date" => op.effective_date.iso8601,
        "sources" => matched.any? ? matched.map(&:source).sort : ["api"],
        "corrects" => originals.uniq.sort
      }
    end
  end

  def canonical(value)
    sorter = ->(v) do
      case v
      when Hash then v.keys.sort.to_h { |k| [k, sorter.(v[k])] }
      when Array then v.map(&sorter)
      else v
      end
    end
    JSON.generate(sorter.(value))
  end

  # Re-render every issued version from its persisted membership and compare bytes and digest.
  def verify(month)
    period = Period.find_by!(starts_on: Date.strptime(month, "%Y-%m"))
    previous = []
    period.close_reports.map do |r|
      ids = r.member_ids
      rendered = render(period, r.version, ids, previous)
      previous = ids
      {"version" => r.version, "body_sha256" => r.body_sha256,
       "rerender_matches" => rendered == r.body_text,
       "sha_matches" => Digest::SHA256.hexdigest(r.body_text) == r.body_sha256}
    end
  end
end
