require_relative "ledger"
require "csv"

class FeedRecord < ActiveRecord::Base; end
class Resolution < ActiveRecord::Base; end
class ResolvedSource < ActiveRecord::Base; end
class CloseReport < ActiveRecord::Base
  self.primary_key = [:period, :version]
end

module Settlement
  module_function

  def lock(key)
    conn = ActiveRecord::Base.connection
    conn.select_value("SELECT pg_advisory_xact_lock(hashtextextended(#{conn.quote(key)}, 0))")
  end

  def import(bank, processor)
    rows = CSV.read(bank, headers: true).map { |r| ["bank", r.to_h] } +
      JSON.parse(File.read(processor)).map { |r| ["processor", r] }
    FeedRecord.transaction do
      refs = rows.map { |_,r| r.fetch("reference") }.uniq.sort
      refs.each { |ref| lock("feed/"+ref) }
      rows.each do |feed, raw|
        r = raw.slice("external_id","reference","kind","amount_cents","value_date","reverses")
        raise ArgumentError, "missing identifier" if %w[external_id reference].any? { |k| r[k].to_s.empty? }
        cents = r.fetch("amount_cents").to_s
        raise ArgumentError, "invalid cents" unless /\A[1-9]\d*\z/.match?(cents)
        r["amount_cents"] = Integer(cents)
        r["value_date"] = Date.iso8601(r.fetch("value_date"))
        row = FeedRecord.find_or_initialize_by(feed: feed, external_id: r["external_id"])
        if row.persisted?
          raise ArgumentError, "conflicting replay #{feed}/#{row.external_id}" unless row.raw == raw
        else
          row.update!(r.merge("raw"=>raw))
        end
      end
      refs.each do |ref|
        group = pending(ref)
        post(group,"auto","exact match") if reason(group) == "exact"
      end
    end
  end

  def pending(ref)
    FeedRecord.where(reference: ref).where.not(id: ResolvedSource.select(:feed_record_id)).order(:feed,:external_id).to_a
  end

  def reason(rows)
    return "resolved" if rows.empty?
    return "duplicate" if Resolution.exists?(reference: rows.first.reference,outcome:"posted") || rows.group_by(&:feed).values.any? { |v| v.size>1 }
    return "missing counterpart" unless rows.size==2
    return "source mismatch" unless rows.map { |r| [r.kind,r.value_date,r.reverses] }.uniq.one?
    return "partial settlement" unless rows.map(&:amount_cents).uniq.one?
    rows.first.kind=="reversal" ? "reversal" : "exact"
  end

  def queue
    FeedRecord.distinct.pluck(:reference).sort.filter_map do |ref|
      rows=pending(ref)
      {reference:ref,reason:reason(rows),sources:rows.map { |r| [r.feed,r.external_id] }} unless rows.empty?
    end
  end

  def resolve(rows,actor,note,op=nil)
    resolution=Resolution.create!(reference:rows.first.reference, outcome:op ? "posted" : "rejected",
      operation_id:op&.operation_id, reason:note, actor:actor)
    rows.each { |r| ResolvedSource.create!(feed_record_id:r.id,resolution_id:resolution.id) }
  end

  def post(rows,actor,note)
    r=rows.first
    cash=r.kind=="reversal" ? "credit" : "debit"
    lines=[["CASH",cash,r.amount_cents],["CLEARING",cash=="credit" ? "debit" : "credit",r.amount_cents]]
    digest=Digest::SHA256.hexdigest(JSON.generate(["USD",r.value_date.iso8601,lines]))
    op=Operation.create!(operation_id:SecureRandom.uuid,currency:"USD",effective_date:r.value_date,request_digest:digest)
    lines.each { |acct,dir,n| Entry.create!(operation_id:op.id,account:acct,direction:dir,amount_cents:n) }
    op.update!(sealed:true)
    resolve(rows,actor,note,op)
    op
  end

  def review(ref,action,actor,note,external_id=nil)
    raise ArgumentError,"actor and reason required" if [actor,note].any? { |s| s.to_s.strip.empty? }
    Resolution.transaction do
      lock("feed/"+ref)
      rows=pending(ref)
      raise ArgumentError,"already resolved" if rows.empty?
      case action
      when "reject"
        selected=external_id ? rows.select { |r| "#{r.feed}/#{r.external_id}"==external_id } : rows
        raise ArgumentError,"unknown source" if selected.empty?
        resolve(selected,actor,note)
        remaining=pending(ref)
        post(remaining,actor,"remaining exact pair after review: "+note) if reason(remaining)=="exact"
      when "approve-reversal"
        original=rows.first.reverses
        raise ArgumentError,"expected matched reversal" unless reason(rows)=="reversal" && original.present?
        lock("reverse/"+original)
        first=Resolution.find_by!(reference:original,outcome:"posted")
        expected=Entry.find_by!(operation_id:first.operation_id,account:"CASH",direction:"debit")
        prior=ResolvedSource.joins("JOIN feed_records f ON f.id=resolved_sources.feed_record_id JOIN resolutions r ON r.id=resolved_sources.resolution_id").where("r.outcome='posted' AND f.reverses=?",original)
        raise ArgumentError,"invalid reversal" unless expected.amount_cents==rows.first.amount_cents && !prior.exists?
        post(rows,actor,note)
      else raise ArgumentError,"unknown action"
      end
    end
  end
end
