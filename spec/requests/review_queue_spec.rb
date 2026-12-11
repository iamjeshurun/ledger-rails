RSpec.describe "Settlement review queue" do
  def token(action = review_import_path)
    get review_queue_path
    Nokogiri::HTML(response.body).at_css(%(form[action="#{action}"] input[name="authenticity_token"]))["value"]
  end

  it "queues an upload, lets a real Solid Queue worker import it, and records a reviewer decision" do
    suffix = SecureRandom.hex(5)
    reference = "REVIEW-#{suffix}"
    bank = Tempfile.new(["bank", ".csv"])
    processor = Tempfile.new(["processor", ".json"])
    bank.write("external_id,reference,kind,amount_cents,value_date,reverses\n#{suffix},#{reference},settlement,800,2040-01-10,\n")
    processor.write(JSON.generate([{ external_id: suffix, reference: reference, kind: "settlement",
      amount_cents: 900, value_date: "2040-01-10", reverses: nil }]))
    [bank, processor].each(&:flush)

    post review_import_path, params: {authenticity_token: token, bank: Rack::Test::UploadedFile.new(bank.path, "text/csv"),
      processor: Rack::Test::UploadedFile.new(processor.path, "application/json")}
    expect(response.status).to eq(303), response.body
    expect(FeedRecord.where(reference: reference)).to be_empty
    expect(SolidQueue::Job.where(class_name: "SettlementImportJob").count).to eq(1)

    worker = Process.spawn({"RAILS_ENV" => "test"}, "bundle", "exec", "ruby", "bin/jobs",
      out: $stdout, err: $stderr)
    Timeout.timeout(20) do
      sleep 0.1 until Match.open_reviews.joins(:feed_record).where(feed_records: {reference: reference}).count == 2
    end
    get review_queue_path
    expect(response.body).to include(reference, "partial settlement", "bank/#{suffix}")
    post review_decisions_path, params: {authenticity_token: token(review_decisions_path), reference: reference, decision: "reject", actor: "Tester", note: "Amounts differ"}
    expect(response).to have_http_status(:see_other)
    decisions = Match.joins(:feed_record).where(feed_records: {reference: reference})
    expect(decisions.pluck(:status, :actor, :note).uniq).to eq([["rejected", "Tester", "Amounts differ"]])
    get review_queue_path
    expect(response.body).not_to include(reference)
  ensure
    if worker
      Process.kill("TERM", worker)
      Process.wait(worker)
    end
    bank&.close!
    processor&.close!
  end

  it "rejects a missing upload without queuing a job" do
    expect { post review_import_path, params: {authenticity_token: token} }.not_to change(SolidQueue::Job, :count)
    expect(response).to have_http_status(:unprocessable_entity)
  end
end
