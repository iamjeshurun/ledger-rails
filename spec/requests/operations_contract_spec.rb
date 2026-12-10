RSpec.describe "Settlement posting contract v1", type: :request do
  let(:id) { SecureRandom.uuid }

  def post_json(body)
    post "/api/operations", params: body.to_json, headers: {"CONTENT_TYPE" => "application/json"}
  end

  it "passes the eight shared HTTP steps in order" do
    original_digest = ContractFixtures.data["vectors"].first["sha256"]
    ContractFixtures.data["http_steps"].each do |method, name, status, outcome|
      method == "GET" ? get("/api/operations/#{id}") : post_json(fixture_request(name, id))
      body = response.parsed_body
      expect(response.status).to eq(status), "#{method} #{name}: #{response.body}"
      if outcome == "posted"
        expect(body).to include("operation_id" => id, "status" => "posted", "request_digest" => original_digest)
        expect(body["ledger_seq"]).to be_a(Integer)
      else
        expect(body).to eq("error" => outcome)
      end
    end
  end

  it "returns the original receipt, including sequence, for an equivalent repeat and for lookup" do
    post_json(fixture_request("original", id))
    first = response.parsed_body
    post_json(fixture_request("permuted", id))
    expect(response).to have_http_status(200)
    expect(response.parsed_body).to eq(first)
    get "/api/operations/#{id}"
    expect(response.parsed_body).to eq(first)
  end

  it "leaves the original operation intact after a 409 conflict" do
    post_json(fixture_request("original", id))
    post_json(fixture_request("conflicting", id))
    expect(response).to have_http_status(409)
    expect(Entry.where(operation_id: id).pluck(:account, :direction, :amount_cents).sort)
      .to eq([["CASH", "debit", 1250], ["CLEARING", "credit", 1250]])
  end

  it "writes nothing for an invalid posting or an unknown account" do
    post_json(fixture_request("unbalanced", id))
    expect(response).to have_http_status(422)
    unknown = fixture_request("original", id)
    unknown["entries"] = unknown["entries"].map { |e| e.merge("account" => "NOPE") }
    post_json(unknown)
    expect(response).to have_http_status(422)
    expect(Operation.where(operation_id: id).count).to eq(0)
    expect(Entry.where(operation_id: id).count).to eq(0)
  end

  it "returns 404 for a malformed lookup ID" do
    get "/api/operations/not-a-uuid"
    expect(response).to have_http_status(404)
    expect(response.parsed_body).to eq("error" => "operation_not_found")
  end
end
