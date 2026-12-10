require "rails"
require "action_controller/railtie"
require "active_record"
require "digest"
require "date"

class LedgerApp < Rails::Application
  config.load_defaults 8.0
  config.api_only = true
  config.eager_load = false
  config.hosts << "ledger"
  config.secret_key_base = ENV.fetch("SECRET_KEY_BASE") { SecureRandom.hex(64) }
end
ActiveRecord::Base.establish_connection(ENV.fetch("DATABASE_URL"))
class Operation < ActiveRecord::Base
  self.primary_key = "operation_id"
  def receipt
    attributes.slice("operation_id", "request_digest", "ledger_seq").merge("status" => "posted")
  end
end
class Entry < ActiveRecord::Base; end
class Account < ActiveRecord::Base; end

class OperationsController < ActionController::API
  wrap_parameters false
  UUID = /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/
  def show
    op = Operation.find_by(operation_id: params[:id]) if UUID.match?(params[:id])
    op ? render(json: op.receipt) : render(json: {error: "operation_not_found"}, status: 404)
  end

  def create
    body = JSON.parse(request.raw_post)
    raise ArgumentError unless body.is_a?(Hash) && body.keys.sort == %w[currency effective_date entries operation_id]
    id, date, entries = body.values_at("operation_id","effective_date","entries")
    raise ArgumentError unless id.is_a?(String) && UUID.match?(id) && body["currency"] == "USD"
    raise ArgumentError unless date.is_a?(String) && /\A\d{4}-\d\d-\d\d\z/.match?(date) && Date.iso8601(date).year.positive?
    raise ArgumentError unless entries.is_a?(Array) && entries.size >= 2
    lines = entries.map do |entry|
      raise ArgumentError unless entry.is_a?(Hash) && entry.keys.sort == %w[account amount_cents direction]
      account, direction, amount = entry.values_at("account","direction","amount_cents")
      raise ArgumentError unless account.is_a?(String) && /\A[A-Za-z0-9_-]{1,64}\z/.match?(account)
      raise ArgumentError unless %w[debit credit].include?(direction) && amount.is_a?(Integer) && amount.between?(1, 2**63-1)
      [account,direction,amount]
    end.sort
    raise ArgumentError unless lines.sum { |_,d,n| d == "debit" ? n : -n }.zero?
    accounts = lines.map(&:first).uniq
    raise ArgumentError unless Account.where(code: accounts).count == accounts.length
    digest = Digest::SHA256.hexdigest(JSON.generate(["USD", date, lines]))
    op = Operation.transaction do
      posting = Operation.create!(operation_id: id, currency: "USD", effective_date: date, request_digest: digest)
      entries.each { |entry| Entry.create!(entry.merge("operation_id" => id)) }
      posting.update!(sealed: true)
      posting.reload
    end
    render json: op.receipt, status: 201
  rescue ActiveRecord::RecordNotUnique
    existing = Operation.find_by!(operation_id: id)
    existing.request_digest == digest ? render(json: existing.receipt) : render(json: {error: "operation_id_conflict"}, status: 409)
  rescue ArgumentError, JSON::ParserError
    render json: {error: "invalid_operation"}, status: 422
  end
end
LedgerApp.initialize!
LedgerApp.routes.draw do
  post "/api/operations", to: "operations#create"
  get "/api/operations/:id", to: "operations#show"
end
