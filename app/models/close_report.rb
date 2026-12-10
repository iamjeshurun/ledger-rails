# An issued close report. Immutable: body_text holds the exact issued bytes and body_sha256 their digest.
class CloseReport < ApplicationRecord
  belongs_to :period
  belongs_to :supersedes, class_name: "CloseReport", optional: true
  has_many :close_report_members

  def member_ids = close_report_members.pluck(:operation_id).sort
end
