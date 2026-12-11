class ReviewQueueController < ActionController::Base
  protect_from_forgery with: :exception
  MAX_UPLOAD_BYTES = 1.megabyte

  def index
    @queue = Settlement.queue
  end

  def import
    bank = upload(:bank)
    processor = upload(:processor)
    rows = Settlement.read_files(bank: bank.path, processor: processor.path)
    rows.each { |_, raw| Settlement.normalize(raw) }
    job = SettlementImportJob.perform_later(rows)
    raise ArgumentError, "import could not be queued" unless job.successfully_enqueued?
    redirect_to review_queue_path, status: :see_other, notice: "Import queued."
  rescue ArgumentError, CSV::MalformedCSVError, JSON::ParserError => error
    render_review_error(error)
  end

  def decide
    Settlement.review(reference: params.require(:reference), action: params.require(:decision),
      actor: params.require(:actor), note: params.require(:note), source: params[:source].presence)
    redirect_to review_queue_path, status: :see_other, notice: "Decision recorded."
  rescue ArgumentError, ActionController::ParameterMissing => error
    render_review_error(error)
  end

  private

  def upload(key)
    file = params[key]
    unless file.is_a?(ActionDispatch::Http::UploadedFile) && file.size.between?(1,MAX_UPLOAD_BYTES)
      raise ArgumentError, "provide a nonempty #{key} file of at most 1 MiB"
    end
    file
  end

  def render_review_error(error)
    @error = error.message
    @queue = Settlement.queue
    render :index, status: :unprocessable_entity
  end
end
