module Api
  class OperationsController < ApplicationController
    wrap_parameters false

    def show
      op = Operation.find_by(operation_id: params[:id]) if PostingRequest::UUID.match?(params[:id])
      op ? render(json: op.receipt) : render(json: {error: "operation_not_found"}, status: 404)
    end

    def create
      result = LedgerPosting.post!(PostingRequest.parse(request.raw_post))
      render json: result.operation.receipt, status: result.created ? 201 : 200
    rescue LedgerPosting::Conflict
      render json: {error: "operation_id_conflict"}, status: 409
    rescue ArgumentError
      render json: {error: "invalid_operation"}, status: 422
    end
  end
end
