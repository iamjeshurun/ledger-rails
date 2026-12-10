namespace :close do
  desc "Issue the next close report for PERIOD=YYYY-MM (no-op if membership is unchanged)"
  task issue: :environment do
    result = PeriodClose.issue!(ENV.fetch("PERIOD"))
    r = result[:report]
    puts JSON.pretty_generate("issued" => result[:issued], "period" => ENV["PERIOD"], "version" => r.version,
      "operations" => r.body["operations"], "balances" => r.body["balances"], "body_sha256" => r.body_sha256)
  end

  desc "Re-render every issued version of PERIOD=YYYY-MM from its membership; fail on any byte difference"
  task verify: :environment do
    rows = PeriodClose.verify(ENV.fetch("PERIOD"))
    puts JSON.pretty_generate(rows)
    abort "close report mismatch" unless rows.all? { |r| r["rerender_matches"] && r["sha_matches"] }
  end

  desc "M3 fixture scenario for 2026-10: import, close v1, late reviewer decisions, revise to v2, verify"
  task m3: :environment do
    month = "2026-10"
    Settlement.import(Settlement.read_files(bank: Rails.root.join("fixtures/feeds/bank.csv"),
      processor: Rails.root.join("fixtures/feeds/processor.json")))
    v1 = PeriodClose.issue!(month)[:report]
    v1 = Period.find_by!(starts_on: Date.new(2026, 10, 1)).close_reports.first
    open_refs = Settlement.queue.map { |q| q[:reference] }
    Settlement.review(reference: "S-200", action: "reject", actor: "m3-fixture", note: "bank sent B03 twice",
      source: "bank/B03") if open_refs.include?("S-200")
    Settlement.review(reference: "R-100", action: "approve-reversal", actor: "m3-fixture",
      note: "chargeback confirmed") if open_refs.include?("R-100")
    PeriodClose.issue!(month)
    reports = Period.find_by!(starts_on: Date.new(2026, 10, 1)).close_reports.to_a
    summary = reports.map do |r|
      {"version" => r.version, "operations" => r.body["operations"], "balances" => r.body["balances"],
       "adjustments" => r.body["adjustments"]&.map { |a| a.slice("sources", "corrects", "net") },
       "changes" => r.body["changes"], "body_sha256" => r.body_sha256}
    end
    puts JSON.pretty_generate(summary)
    abort "expected v1 and v2" unless reports.map(&:version) == [1, 2]
    abort "v1 bytes changed" unless reports.first.body_sha256 == v1.body_sha256
  end
end
