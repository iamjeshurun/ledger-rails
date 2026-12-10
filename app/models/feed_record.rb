class FeedRecord < ApplicationRecord
  has_one :match

  def source = "#{feed}/#{external_id}"
end
