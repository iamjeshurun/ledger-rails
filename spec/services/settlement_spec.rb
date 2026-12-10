RSpec.describe Settlement do
  # Fresh references per example: feed history is append-only, so examples cannot clean up.
  let(:sfx) { SecureRandom.hex(4) }

  def bank(id, ref, cents, date: "2026-10-01", kind: "settlement", reverses: nil)
    ["bank", {"external_id" => "B#{id}-#{sfx}", "reference" => "#{ref}-#{sfx}", "kind" => kind,
              "amount_cents" => cents.to_s, "value_date" => date, "reverses" => reverses && "#{reverses}-#{sfx}"}]
  end

  def processor(id, ref, cents, date: "2026-10-01", kind: "settlement", reverses: nil)
    ["processor", {"external_id" => "P#{id}-#{sfx}", "reference" => "#{ref}-#{sfx}", "kind" => kind,
                   "amount_cents" => cents, "value_date" => date, "reverses" => reverses && "#{reverses}-#{sfx}"}]
  end

  def matches_for(ref)
    Match.joins(:feed_record).where(feed_records: {reference: "#{ref}-#{sfx}"}).order("feed_records.feed, feed_records.external_id")
  end

  def cash_net(op_ids)
    Entry.where(operation_id: op_ids, account: "CASH").sum("CASE direction WHEN 'debit' THEN amount_cents ELSE -amount_cents END")
  end

  describe "fixture feeds" do
    let(:rows) { Settlement.read_files(bank: Rails.root.join("fixtures/feeds/bank.csv"), processor: Rails.root.join("fixtures/feeds/processor.json")) }
    let(:expected) { JSON.parse(Rails.root.join("fixtures/feeds/expected.json").read) }

    it "posts exact matches, queues the rest with reasons, and is idempotent on replay" do
      expect(Settlement.import(rows)).to eq(expected)
      ops = Operation.count
      expect(Settlement.import(rows)).to eq(expected)
      expect(Operation.count).to eq(ops)
      expect(FeedRecord.where(reference: %w[S-100 S-200 S-300 R-100]).count).to eq(9)

      op_id = Match.joins(:feed_record).find_by(feed_records: {reference: "S-100", feed: "bank"}).operation_id
      expect(op_id).to eq(LedgerPosting.operation_id_for("settlement/S-100"))
      expect(Entry.where(operation_id: op_id).pluck(:account, :direction, :amount_cents).sort)
        .to eq([["CASH", "debit", 1250], ["CLEARING", "credit", 1250]])
      expect(Settlement.queue.select { |q| %w[S-200 S-300 R-100].include?(q[:reference]) }.map { |q| q.values_at(:reference, :reason) })
        .to eq([["R-100", "reversal"], ["S-200", "duplicate"], ["S-300", "partial settlement"]])
    end
  end

  it "posts through the contract path: the receipt is retrievable over the API with a matching digest" do
    Settlement.import([bank(1, "S", 900), processor(1, "S", 900)])
    op = Operation.find(matches_for("S").first.operation_id)
    body = {"operation_id" => op.operation_id, "currency" => "USD", "effective_date" => "2026-10-01",
            "entries" => [{"account" => "CASH", "direction" => "debit", "amount_cents" => 900},
                          {"account" => "CLEARING", "direction" => "credit", "amount_cents" => 900}]}
    expect(op.request_digest).to eq(PostingRequest.new(body).digest)
    expect(op.sealed).to be(true)
  end

  it "rejects a conflicting replay and writes nothing from that import" do
    Settlement.import([bank(1, "S", 500), processor(1, "S", 500)])
    changed = bank(1, "S", 501)
    expect { Settlement.import([changed, bank(2, "T", 10)]) }.to raise_error(ArgumentError, /conflicting replay/)
    expect(FeedRecord.where(reference: "T-#{sfx}")).not_to exist
  end

  it "rejects malformed rows" do
    expect { Settlement.import([bank(1, "S", 0)]) }.to raise_error(ArgumentError, /cents/)
    expect { Settlement.import([bank(1, "S", 5, date: "2026-02-30")]) }.to raise_error(ArgumentError, /value_date/)
    expect { Settlement.import([bank(1, "S", 5, kind: "reversal")]) }.to raise_error(ArgumentError, /original/)
  end

  it "queues a lone record and a field mismatch with their reasons" do
    Settlement.import([bank(1, "L", 100), bank(2, "M", 100, date: "2026-10-01"), processor(2, "M", 100, date: "2026-10-02")])
    expect(matches_for("L").pluck(:status, :reason)).to eq([["review", "missing counterpart"]])
    expect(matches_for("M").pluck(:reason).uniq).to eq(["source mismatch"])
  end

  it "posts the remaining exact pair after a reviewer rejects the duplicate source" do
    Settlement.import([bank(1, "D", 700), bank(2, "D", 700), processor(1, "D", 700)])
    expect(matches_for("D").pluck(:reason).uniq).to eq(["duplicate"])
    Settlement.review(reference: "D-#{sfx}", action: "reject", actor: "akwasi", note: "bank double-sent", source: "bank/B2-#{sfx}")
    decided = matches_for("D").pluck(:status, :actor, :operation_id)
    expect(decided.count { |s, _, op| s == "rejected" && op.nil? }).to eq(1)
    approved = decided.select { |s, a, op| s == "review" && a == "akwasi" && op }
    expect(approved.size).to eq(2)
    expect(cash_net(approved.map(&:last).uniq)).to eq(700)
    expect(Settlement.queue.map { |q| q[:reference] }).not_to include("D-#{sfx}")
  end

  it "keeps a rejected partial settlement out of the ledger" do
    Settlement.import([bank(1, "P", 800), processor(1, "P", 1000)])
    Settlement.review(reference: "P-#{sfx}", action: "reject", actor: "akwasi", note: "short by 200")
    expect(matches_for("P").pluck(:status, :operation_id).uniq).to eq([["rejected", nil]])
  end

  it "posts an approved reversal once, netting the original to zero" do
    Settlement.import([bank(1, "S", 1250), processor(1, "S", 1250),
                       bank(2, "R", 1250, kind: "reversal", reverses: "S", date: "2026-10-04"),
                       processor(2, "R", 1250, kind: "reversal", reverses: "S", date: "2026-10-04")])
    expect(matches_for("R").pluck(:reason).uniq).to eq(["reversal"])
    Settlement.review(reference: "R-#{sfx}", action: "approve-reversal", actor: "akwasi", note: "chargeback confirmed")
    ops = (matches_for("S").pluck(:operation_id) + matches_for("R").pluck(:operation_id)).uniq
    expect(ops.size).to eq(2)
    expect(cash_net(ops)).to eq(0)
    expect { Settlement.review(reference: "R-#{sfx}", action: "approve-reversal", actor: "akwasi", note: "again") }
      .to raise_error(ArgumentError, /nothing to review/)
  end

  it "refuses to approve a reversal whose original was never posted" do
    Settlement.import([bank(2, "R", 50, kind: "reversal", reverses: "GHOST", date: "2026-10-04"),
                       processor(2, "R", 50, kind: "reversal", reverses: "GHOST", date: "2026-10-04")])
    expect { Settlement.review(reference: "R-#{sfx}", action: "approve-reversal", actor: "akwasi", note: "x") }
      .to raise_error(ArgumentError, /not posted/)
    expect(matches_for("R").pluck(:actor).uniq).to eq([nil])
  end

  it "requires a named reviewer and a note" do
    Settlement.import([bank(1, "P", 800), processor(1, "P", 1000)])
    expect { Settlement.review(reference: "P-#{sfx}", action: "reject", actor: " ", note: "x") }.to raise_error(ArgumentError, /actor/)
  end

  describe "database-enforced history" do
    let(:conn) { ActiveRecord::Base.connection }

    before { Settlement.import([bank(1, "S", 300), processor(1, "S", 300), bank(2, "P", 1), processor(2, "P", 2)]) }

    it "rejects editing or deleting feed records" do
      id = matches_for("S").first.feed_record_id
      expect { conn.execute("UPDATE feed_records SET amount_cents=1 WHERE id=#{id}") }.to raise_error(ActiveRecord::StatementInvalid, /immutable history/)
      expect { conn.execute("DELETE FROM feed_records WHERE id=#{id}") }.to raise_error(ActiveRecord::StatementInvalid, /immutable history/)
    end

    it "rejects changing an automatic match or deciding a review twice" do
      auto = matches_for("S").first.id
      expect { conn.execute("UPDATE matches SET reason='x' WHERE id=#{auto}") }.to raise_error(ActiveRecord::StatementInvalid, /immutable match decision/)
      Settlement.review(reference: "P-#{sfx}", action: "reject", actor: "akwasi", note: "short")
      decided = matches_for("P").first.id
      expect { conn.execute("UPDATE matches SET note='edited' WHERE id=#{decided}") }.to raise_error(ActiveRecord::StatementInvalid, /immutable match decision/)
      expect { conn.execute("DELETE FROM matches WHERE id=#{decided}") }.to raise_error(ActiveRecord::StatementInvalid, /immutable match decision/)
    end

    it "rejects an automatic match without an operation" do
      rec = FeedRecord.create!(feed: "bank", external_id: "X-#{sfx}", reference: "X-#{sfx}", kind: "settlement",
        amount_cents: 1, value_date: "2026-10-01", raw: {})
      expect { Match.create!(feed_record: rec, status: "auto", reason: "exact match") }.to raise_error(ActiveRecord::StatementInvalid, /check/i)
    end
  end
end
