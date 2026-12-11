namespace :cutoff do
  desc "Timed M4 cutoff comparison: SEED=42 RUNS=10 -> reports/cutoff.md and reports/cutoff.json"
  task compare: :environment do
    seed, runs = Integer(ENV.fetch("SEED", "42")), Integer(ENV.fetch("RUNS", "10"))
    load_start = File.read("/proc/loadavg").split.first rescue "n/a"
    results = CutoffCompare.run(seed: seed, runs: runs)
    load_end = File.read("/proc/loadavg").split.first rescue "n/a"
    stat = ->(xs) { s = xs.sort; { "median" => s[s.size / 2], "max" => s.last } }
    rows = results.map do |strategy, rs|
      cs, st = stat.(rs.map { |r| r["close_seconds"] }), stat.(rs.map { |r| r["max_writer_stall_seconds"] })
      "| #{strategy} | #{rs.size} | #{format('%.3f', cs['median'])} / #{format('%.3f', cs['max'])} | " \
        "#{format('%.3f', st['median'])} / #{format('%.3f', st['max'])} | #{rs.sum { |r| r['v1_operations'] }} | " \
        "#{rs.sum { |r| r['adjustments'] }} | #{rs.sum { |r| r['unexplained'] }} | #{rs.all? { |r| r['v1_bytes_unchanged'] }} |"
    end
    postings = results["snapshot"].sum { |r| r["postings"] }
    md = ["# M4: period close under concurrent writes (seed #{seed}, #{runs} runs per strategy)", "",
          "Each run replays CutoffScenario(seed + i): 40 postings to one period over ~2 s, 6 of them held open",
          "200-800 ms, and one close at 1 s. Both strategies replay the same plans. #{postings} postings per strategy.", "",
          "| strategy | runs | close seconds (median / max) | worst writer stall s (median / max) | ops in v1 | adjustments | unexplained | v1 bytes unchanged |",
          "|---|---:|---|---|---:|---:|---:|---|", *rows, "",
          "Host 1-minute load (container view of /proc/loadavg): #{load_start} at start, #{load_end} at end.",
          "Timings are from one Docker host and are illustrative, not production figures."]
    FileUtils.mkdir_p("reports")
    File.write("reports/cutoff.md", md.join("\n") + "\n")
    File.write("reports/cutoff.json", JSON.pretty_generate(results) + "\n")
    puts md
    abort "unexplained differences" if results.values.flatten.any? { |r| r["unexplained"] != 0 }
  end
end
