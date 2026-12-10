namespace :settlement do
  desc "Import the bank and processor feeds (default: fixtures) and print the summary; fail if it differs from EXPECTED"
  task import: :environment do
    bank = ENV.fetch("BANK", Rails.root.join("fixtures/feeds/bank.csv").to_s)
    processor = ENV.fetch("PROCESSOR", Rails.root.join("fixtures/feeds/processor.json").to_s)
    summary = Settlement.import(Settlement.read_files(bank: bank, processor: processor))
    puts JSON.pretty_generate(summary)
    expected = ENV.fetch("EXPECTED", Rails.root.join("fixtures/feeds/expected.json").to_s)
    if expected.present? && File.exist?(expected) && JSON.parse(File.read(expected)) != summary
      abort "summary differs from #{expected}"
    end
  end

  desc "Print the open review queue"
  task queue: :environment do
    puts JSON.pretty_generate(Settlement.queue)
  end

  desc "Decide a queued reference: REFERENCE ACTION(reject|approve-reversal) ACTOR NOTE [SOURCE=feed/external_id]"
  task review: :environment do
    Settlement.review(reference: ENV.fetch("REFERENCE"), action: ENV.fetch("ACTION"),
      actor: ENV.fetch("ACTOR"), note: ENV.fetch("NOTE"), source: ENV["SOURCE"])
    puts JSON.pretty_generate(Settlement.queue)
  end
end
