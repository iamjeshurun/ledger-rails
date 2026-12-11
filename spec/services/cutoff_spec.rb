# M4 scenario from SPEC: hold a low-sequence posting open, commit a higher sequence, issue v1, then
# commit the first. Compares the two cutoff strategies on the same interleaving.
RSpec.describe "Period close cutoff under concurrent writes" do
  let(:start) { Date.new(3000 + rand(900), rand(1..12), 1) }
  let(:month) { start.strftime("%Y-%m") }

  def posting(cents)
    PostingRequest.new("operation_id" => SecureRandom.uuid, "currency" => "USD", "effective_date" => (start + 1).iso8601,
      "entries" => [{"account" => "CASH", "direction" => "debit", "amount_cents" => cents},
                    {"account" => "CLEARING", "direction" => "credit", "amount_cents" => cents}])
  end

  # Starts a posting in its own connection and holds it uncommitted until `release` is pushed.
  def hold_open(req)
    started, release = Queue.new, Queue.new
    t = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        ActiveRecord::Base.transaction do
          op = LedgerPosting.post!(req).operation
          started << op.ledger_seq
          release.pop
        end
      end
    end
    [t, started.pop, release]
  end

  def unexplained(reports)
    # Every operation dated in the period must be in the latest version, and each version's
    # balances must equal the sum of its members' entries.
    latest = reports.last
    in_period = Operation.where(effective_date: start..start.end_of_month).pluck(:operation_id).sort
    missing = in_period - latest.member_ids
    mismatched = reports.reject { |r| r.body["balances"] == PeriodClose.balances(r.member_ids) }
    missing.size + mismatched.size
  end

  it "snapshot: v1 omits the in-flight low sequence, v2 adds it as a traced adjustment" do
    t, low_seq, release = hold_open(posting(100))
    high = LedgerPosting.post!(posting(200)).operation
    expect(high.ledger_seq).to be > low_seq
    v1 = PeriodClose.issue!(month, strategy: :snapshot)[:report]
    expect(v1.member_ids).to eq([high.operation_id])
    release << :commit
    t.join
    v2 = PeriodClose.issue!(month, strategy: :snapshot)[:report]
    expect(v2.version).to eq(2)
    expect(v2.body["adjustments"].map { |a| a["ledger_seq"] }).to eq([low_seq])
    reports = v2.period.close_reports.to_a
    expect(unexplained(reports)).to eq(0)
    expect(reports.first.body_text).to eq(v1.body_text)
  end

  it "lock: the close waits for the in-flight posting, so v1 is complete and no revision is needed" do
    t, low_seq, release = hold_open(posting(100))
    high = LedgerPosting.post!(posting(200)).operation
    issued = Queue.new
    closer = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection { issued << PeriodClose.issue!(month, strategy: :lock)[:report] }
    end
    sleep 0.5
    expect(issued).to be_empty, "close must wait for the open posting"
    release << :commit
    t.join
    closer.join
    v1 = issued.pop
    expect(v1.version).to eq(1)
    expect(v1.body["operations"]).to eq(2)
    expect(v1.body["members"].map { |m| m["ledger_seq"] }).to eq([low_seq, high.ledger_seq])
    expect(PeriodClose.issue!(month, strategy: :lock)[:issued]).to be(false)
    expect(unexplained(v1.period.close_reports.to_a)).to eq(0)
  end

  it "rejects an unknown strategy" do
    expect { PeriodClose.issue!(month, strategy: :guess) }.to raise_error(ArgumentError)
  end
end
