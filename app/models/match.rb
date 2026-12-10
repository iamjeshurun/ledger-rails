# One decision per feed record: auto (posted on import), review (queued; later approved with an
# operation or left open) or rejected (by a named reviewer). The original queue reason is kept.
class Match < ApplicationRecord
  belongs_to :feed_record
  scope :open_reviews, -> { where(status: "review", actor: nil) }
end
