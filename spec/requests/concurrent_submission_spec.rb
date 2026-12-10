RSpec.describe "Concurrent identical submissions", type: :request do
  it "yields one 201 and one 200 with identical receipts and a single posting" do
    id = SecureRandom.uuid
    payload = fixture_request("original", id).to_json
    barrier = Concurrent::CyclicBarrier.new(2)
    results = Array.new(2) do
      Thread.new do
        session = ActionDispatch::Integration::Session.new(Rails.application)
        barrier.wait(10)
        session.post "/api/operations", params: payload, headers: {"CONTENT_TYPE" => "application/json"}
        [session.response.status, session.response.parsed_body]
      end
    end.map(&:value)

    expect(results.map(&:first).sort).to eq([200, 201])
    expect(results[0][1]).to eq(results[1][1])
    expect(Operation.where(operation_id: id).count).to eq(1)
    expect(Entry.where(operation_id: id).count).to eq(2)
  end
end
