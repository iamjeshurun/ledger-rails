module Api
  class OperationsController < ApplicationController
    wrap_parameters false

    def show
      op = Operation.find_by(operation_id: params[:id]) if PostingRequest::UUID.match?(params[:id])
      op ? render(json: op.receipt) : render(json: {error: "operation_not_found"}, status: 404)
    end

    def create
      posting = PostingRequest.parse(request.raw_post)
      codes = posting.account_codes
      raise ArgumentError unless Account.where(code: codes).count == codes.length
      op = Operation.transaction do
        created = Operation.create!(operation_id: posting.operation_id, currency: "USD",
          effective_date: posting.effective_date, request_digest: posting.digest)
        posting.entries.each { |entry| Entry.create!(entry.merge("operation_id" => posting.operation_id)) }
        created.update!(sealed: true)
        created.reload
      end
      render json: op.receipt, status: 201
    rescue ActiveRecord::RecordNotUnique
      existing = Operation.find_by!(operation_id: posting.operation_id)
      if existing.request_digest == posting.digest
        render json: existing.receipt
      else
        render json: {error: "operation_id_conflict"}, status: 409
      end
    rescue ArgumentError
      render json: {error: "invalid_operation"}, status: 422
    end
  end
end
