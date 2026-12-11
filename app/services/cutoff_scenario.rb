# Seeded M4 workload: postings to one period, some held open across the close, plus late approvals.
# The same SEED gives the same plan for both cutoff strategies. The timed comparison
# (`make m4 SEED=42` -> reports/cutoff.md) is held until the canary benchmark has finished.
class CutoffScenario
  Step = Struct.new(:at_ms, :kind, :cents, :hold_ms, keyword_init: true)

  attr_reader :seed, :steps

  def initialize(seed:, postings: 40, held: 6, close_at_ms: 1_000)
    rng = Random.new(seed)
    @seed = seed
    @steps = Array.new(postings) do |i|
      held_open = i < held
      Step.new(at_ms: rng.rand(0..close_at_ms * 2), kind: held_open ? :held_posting : :posting,
               cents: rng.rand(1..50_000), hold_ms: held_open ? rng.rand(200..800) : 0)
    end.sort_by(&:at_ms)
    @steps << Step.new(at_ms: close_at_ms, kind: :close, cents: 0, hold_ms: 0)
    @steps.sort_by! { |s| [s.at_ms, s.kind == :close ? 1 : 0] }
  end

  def to_h
    {"seed" => seed, "steps" => steps.map(&:to_h)}
  end
end
