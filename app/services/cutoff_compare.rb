# Timed M4 comparison: replay one seeded CutoffScenario against each cutoff strategy in its own
# fresh period, RUNS times, and report time to close, writer stall, adjustments and unexplained
# differences (which must be 0).
class CutoffCompare
  def self.run(seed:, runs:)
    results = { "snapshot" => [], "lock" => [] }
    runs.times do |i|
      %w[snapshot lock].each { |strategy| results[strategy] << once(CutoffScenario.new(seed: seed + i), strategy.to_sym) }
    end
    results
  end

  def self.once(scenario, strategy)
    start = Date.new(2500 + rand(400), rand(1..12), 1)
    month = start.strftime("%Y-%m")
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    at = ->(ms) { sleep([t0 + ms / 1000.0 - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max) }
    stalls = Queue.new
    close = nil
    threads = scenario.steps.map do |step|
      Thread.new do
        at.(step.at_ms)
        ActiveRecord::Base.connection_pool.with_connection do
          if step.kind == :close
            c0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            report = PeriodClose.issue!(month, strategy: strategy)[:report]
            close = { "seconds" => Process.clock_gettime(Process::CLOCK_MONOTONIC) - c0, "v1_operations" => report.body["operations"] }
          else
            req = PostingRequest.new("operation_id" => SecureRandom.uuid, "currency" => "USD",
              "effective_date" => (start + 1).iso8601,
              "entries" => [{ "account" => "CASH", "direction" => "debit", "amount_cents" => step.cents },
                            { "account" => "CLEARING", "direction" => "credit", "amount_cents" => step.cents }])
            p0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            ActiveRecord::Base.transaction do
              LedgerPosting.post!(req)
              sleep(step.hold_ms / 1000.0) if step.hold_ms.positive?
            end
            stalls << (Process.clock_gettime(Process::CLOCK_MONOTONIC) - p0 - step.hold_ms / 1000.0)
          end
        end
      end
    end
    threads.each(&:join)
    final = PeriodClose.issue!(month, strategy: strategy)[:report]
    reports = final.period.close_reports.to_a
    in_period = Operation.where(effective_date: start..start.end_of_month).pluck(:operation_id).sort
    unexplained = (in_period - reports.last.member_ids).size +
                  reports.count { |r| r.body["balances"] != PeriodClose.balances(r.member_ids) }
    writes = []
    writes << stalls.pop until stalls.empty?
    { "close_seconds" => close["seconds"], "v1_operations" => close["v1_operations"], "versions" => reports.size,
      "adjustments" => reports.sum { |r| (r.body["adjustments"] || []).size }, "unexplained" => unexplained,
      "postings" => in_period.size, "max_writer_stall_seconds" => writes.max, "v1_bytes_unchanged" => reports.first.body_sha256 == Digest::SHA256.hexdigest(reports.first.body_text) }
  end
end
