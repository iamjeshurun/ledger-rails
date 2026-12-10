RSpec.describe PostingRequest do
  ContractFixtures.data["vectors"].each do |vector|
    it "reproduces the #{vector['name']} digest vector" do
      req = PostingRequest.new(vector["request"])
      expect(req.canonical).to eq(vector["canonical"])
      expect(req.digest).to eq(vector["sha256"])
    end
  end

  it "treats a line permutation as the same request" do
    a = PostingRequest.new(fixture_request("original", SecureRandom.uuid))
    b = PostingRequest.new(fixture_request("permuted", SecureRandom.uuid))
    expect(a.digest).to eq(b.digest)
  end

  ContractFixtures.data["invalid"].each_key do |name|
    it "rejects the #{name} fixture" do
      expect { PostingRequest.new(fixture_request(name, SecureRandom.uuid)) }.to raise_error(ArgumentError)
    end
  end

  {
    "an unknown key" => ->(b) { b.merge("memo" => "x") },
    "a zero amount" => ->(b) { b.merge("entries" => b["entries"].map { |e| e.merge("amount_cents" => 0) }) },
    "a non-USD currency" => ->(b) { b.merge("currency" => "EUR") },
    "an uppercase UUID" => ->(b) { b.merge("operation_id" => b["operation_id"].upcase) },
    "an impossible date" => ->(b) { b.merge("effective_date" => "2026-02-30") },
    "a string amount" => ->(b) { b.merge("entries" => b["entries"].map { |e| e.merge("amount_cents" => "1250") }) }
  }.each do |label, mutate|
    it "rejects #{label}" do
      expect { PostingRequest.new(mutate.(fixture_request("original", SecureRandom.uuid))) }.to raise_error(ArgumentError)
    end
  end

  it "rejects malformed JSON" do
    expect { PostingRequest.parse("{") }.to raise_error(ArgumentError)
  end
end
