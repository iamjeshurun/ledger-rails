RSpec.describe PeriodClose do
  # Each example uses its own month: periods, reports and postings are immutable and shared.
  let(:start) { Date.new(2100 + rand(800), rand(1..12), 1) }
  let(:month) { start.strftime("%Y-%m") }
  let(:sfx) { SecureRandom.hex(4) }

  def post_api(cents, day: 2)
    body = {"operation_id" => SecureRandom.uuid, "currency" => "USD", "effective_date" => (start + day - 1).iso8601,
            "entries" => [{"account" => "CASH", "direction" => "debit", "amount_cents" => cents},
                          {"account" => "CLEARING", "direction" => "credit", "amount_cents" => cents}]}
    LedgerPosting.post!(PostingRequest.new(body)).operation
  end

  def feed(feed, id, ref, cents, kind: "settlement", reverses: nil, day: 3)
    [feed, {"external_id" => "#{id}-#{sfx}", "reference" => "#{ref}-#{sfx}", "kind" => kind,
            "amount_cents" => cents.to_s, "value_date" => (start + day - 1).iso8601,
            "reverses" => reverses && "#{reverses}-#{sfx}"}]
  end

  it "issues v1 from the operations dated in the period and closes it" do
    a = post_api(100)
    post_api(999, day: 40) # next month: not a member
    result = PeriodClose.issue!(month)
    report = result[:report]
    expect(result[:issued]).to be(true)
    expect(report.version).to eq(1)
    expect(report.member_ids).to eq([a.operation_id])
    expect(report.body).to include("operations" => 1, "balances" => {"CASH" => 100, "CLEARING" => -100}, "supersedes_version" => nil)
    expect(report.body["members"].first).to include("sources" => ["api"], "corrects" => [])
    expect(report.body_sha256).to eq(Digest::SHA256.hexdigest(report.body_text))
    expect(report.period.status).to eq("closed")
  end

  it "does not issue a new version when nothing changed" do
    post_api(100)
    v1 = PeriodClose.issue!(month)[:report]
    again = PeriodClose.issue!(month)
    expect(again[:issued]).to be(false)
    expect(again[:report].id).to eq(v1.id)
  end

  it "revises with a superseding v2 whose changes trace to source events, leaving v1 byte-identical" do
    Settlement.import([feed("bank", "B1", "S", 1250), feed("processor", "P1", "S", 1250),
                       feed("bank", "B2", "R", 1250, kind: "reversal", reverses: "S", day: 4),
                       feed("processor", "P2", "R", 1250, kind: "reversal", reverses: "S", day: 4)])
    v1 = PeriodClose.issue!(month)[:report]
    v1_bytes, v1_sha = v1.body_text, v1.body_sha256
    original = v1.member_ids.first

    Settlement.review(reference: "R-#{sfx}", action: "approve-reversal", actor: "akwasi", note: "late chargeback")
    late = post_api(40)
    v2 = PeriodClose.issue!(month)[:report]

    expect(v2.version).to eq(2)
    expect(v2.supersedes_id).to eq(v1.id)
    expect(v2.body["supersedes_version"]).to eq(1)
    adjustments = v2.body["adjustments"]
    expect(adjustments.size).to eq(2)
    reversal = adjustments.find { |a| a["corrects"].any? }
    expect(reversal["corrects"]).to eq([original])
    expect(reversal["sources"]).to eq(["bank/B2-#{sfx}", "processor/P2-#{sfx}"])
    expect(adjustments.find { |a| a["operation_id"] == late.operation_id }["sources"]).to eq(["api"])
    expect(v2.body["changes"]).to eq("CASH" => {"from" => 1250, "to" => 40, "delta" => -1210},
                                     "CLEARING" => {"from" => -1250, "to" => -40, "delta" => 1210})
    net = adjustments.map { |a| a["net"] }.each_with_object(Hash.new(0)) { |h, acc| h.each { |k, v| acc[k] += v } }
    expect(net).to eq(v2.body["changes"].transform_values { |c| c["delta"] })

    expect(CloseReport.find(v1.id).body_text).to eq(v1_bytes)
    expect(CloseReport.find(v1.id).body_sha256).to eq(v1_sha)
    expect(PeriodClose.verify(month)).to all(include("rerender_matches" => true, "sha_matches" => true))
  end

  describe "database-enforced history" do
    let(:conn) { ActiveRecord::Base.connection }

    it "rejects edits to issued reports, their membership and a backwards period status" do
      post_api(5)
      v1 = PeriodClose.issue!(month)[:report]
      expect { conn.execute("UPDATE close_reports SET body_text=body_text WHERE id=#{v1.id}") }
        .to raise_error(ActiveRecord::StatementInvalid, /immutable history/)
      expect { conn.execute("DELETE FROM close_report_members WHERE close_report_id=#{v1.id}") }
        .to raise_error(ActiveRecord::StatementInvalid, /immutable history/)
      expect { conn.execute("UPDATE periods SET status='open' WHERE id=#{v1.period_id}") }
        .to raise_error(ActiveRecord::StatementInvalid, /forward/)
    end

    it "rejects a revision that skips a version or whose stored bytes differ from its body" do
      post_api(5)
      v1 = PeriodClose.issue!(month)[:report]
      expect {
        CloseReport.create!(period_id: v1.period_id, version: 3, supersedes_id: v1.id, body: {}, body_text: "{}", body_sha256: "x")
      }.to raise_error(ActiveRecord::StatementInvalid, /supersede the previous version/)
      expect {
        CloseReport.create!(period_id: v1.period_id, version: 2, supersedes_id: v1.id, body: {"a" => 1}, body_text: "{}", body_sha256: "x")
      }.to raise_error(ActiveRecord::StatementInvalid, /body and body_text differ/)
    end
  end
end
