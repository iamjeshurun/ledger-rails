class Period < ApplicationRecord
  has_many :close_reports, -> { order(:version) }

  def self.for_month(month) # "2026-10"
    starts = Date.strptime(month, "%Y-%m")
    find_or_create_by!(starts_on: starts) { |p| p.ends_on = starts.end_of_month }
  end

  def label = starts_on.strftime("%Y-%m")
end
