class CloseReportMember < ApplicationRecord
  self.primary_key = %i[close_report_id operation_id]
  belongs_to :close_report
end
