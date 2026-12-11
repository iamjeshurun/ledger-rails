RSpec.describe CutoffScenario do
  it "is deterministic for a seed and different across seeds" do
    expect(described_class.new(seed: 42).to_h).to eq(described_class.new(seed: 42).to_h)
    expect(described_class.new(seed: 42).to_h).not_to eq(described_class.new(seed: 43).to_h)
  end

  it "places one close among the postings with the requested number held open" do
    s = described_class.new(seed: 42, postings: 20, held: 4)
    expect(s.steps.count { |x| x.kind == :close }).to eq(1)
    expect(s.steps.count { |x| x.kind == :held_posting }).to eq(4)
    expect(s.steps.map(&:at_ms)).to eq(s.steps.map(&:at_ms).sort)
  end
end
