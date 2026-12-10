# These bypass Rails entirely: PostgreSQL must enforce the ledger invariants on its own.
RSpec.describe "Database-enforced ledger invariants" do
  let(:conn) { ActiveRecord::Base.connection }

  def sql(statement) = conn.execute(statement)

  def posted_operation
    id = SecureRandom.uuid
    ActiveRecord::Base.transaction do
      sql("INSERT INTO operations(operation_id,currency,effective_date,request_digest) VALUES ('#{id}','USD','2026-10-01','x')")
      sql("INSERT INTO entries(operation_id,account,direction,amount_cents) VALUES ('#{id}','CASH','debit',5),('#{id}','CLEARING','credit',5)")
      sql("UPDATE operations SET sealed=true WHERE operation_id='#{id}'")
    end
    id
  end

  def expect_rejected(message, &block)
    expect { ActiveRecord::Base.transaction(&block) }.to raise_error(ActiveRecord::StatementInvalid, /#{Regexp.escape(message)}/)
  end

  it "accepts a balanced, sealed posting" do
    expect(Entry.where(operation_id: posted_operation).count).to eq(2)
  end

  it "rejects an unbalanced posting at commit" do
    id = SecureRandom.uuid
    expect_rejected("unbalanced or unsealed posting") do
      sql("INSERT INTO operations(operation_id,currency,effective_date,request_digest) VALUES ('#{id}','USD','2026-10-01','x')")
      sql("INSERT INTO entries(operation_id,account,direction,amount_cents) VALUES ('#{id}','CASH','debit',10),('#{id}','CLEARING','credit',9)")
      sql("UPDATE operations SET sealed=true WHERE operation_id='#{id}'")
    end
    expect(Operation.where(operation_id: id)).not_to exist
  end

  it "rejects an operation left unsealed or with fewer than two entries" do
    id = SecureRandom.uuid
    expect_rejected("unbalanced or unsealed posting") do
      sql("INSERT INTO operations(operation_id,currency,effective_date,request_digest) VALUES ('#{id}','USD','2026-10-01','x')")
      sql("INSERT INTO entries(operation_id,account,direction,amount_cents) VALUES ('#{id}','CASH','debit',10),('#{id}','CLEARING','credit',10)")
    end
    expect_rejected("unbalanced or unsealed posting") do
      sql("INSERT INTO operations(operation_id,currency,effective_date,request_digest) VALUES ('#{id}','USD','2026-10-01','x')")
      sql("UPDATE operations SET sealed=true WHERE operation_id='#{id}'")
    end
  end

  it "rejects a balanced pair appended to a sealed operation" do
    id = posted_operation
    expect_rejected("operation sealed") do
      sql("INSERT INTO entries(operation_id,account,direction,amount_cents) VALUES ('#{id}','CASH','debit',3),('#{id}','CLEARING','credit',3)")
    end
    expect(Entry.where(operation_id: id).count).to eq(2)
  end

  it "rejects updating or deleting entries" do
    id = posted_operation
    expect_rejected("immutable entry") { sql("UPDATE entries SET amount_cents=6 WHERE operation_id='#{id}'") }
    expect_rejected("immutable entry") { sql("DELETE FROM entries WHERE operation_id='#{id}'") }
  end

  it "rejects changing, unsealing or deleting a posted operation" do
    id = posted_operation
    expect_rejected("immutable operation") { sql("UPDATE operations SET request_digest='y' WHERE operation_id='#{id}'") }
    expect_rejected("immutable operation") { sql("UPDATE operations SET sealed=false WHERE operation_id='#{id}'") }
    expect_rejected("immutable operation") { sql("DELETE FROM operations WHERE operation_id='#{id}'") }
  end

  it "rejects a duplicate operation ID" do
    id = posted_operation
    expect {
      sql("INSERT INTO operations(operation_id,currency,effective_date,request_digest) VALUES ('#{id}','USD','2026-10-01','x')")
    }.to raise_error(ActiveRecord::RecordNotUnique)
  end
end
