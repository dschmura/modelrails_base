# A ready stored file, for whoever its holder lets see it, and a not found for anyone else.
# See /docs/developer/stored-files.
class StoredFilesController < ApplicationController
  EXTENSIONS = { "image/jpeg" => "jpg", "image/png" => "png", "image/gif" => "gif", "image/webp" => "webp", "image/heic" => "heic",
                 "image/heif" => "heif", "image/avif" => "avif", "image/svg+xml" => "svg", "application/pdf" => "pdf" }.freeze

  skip_after_action :prevent_authenticated_html_caching
  before_action :set_stored_file
  rescue_from Pundit::NotAuthorizedError, with: :not_found

  def show
    authorize @stored_file

    blob = @stored_file.file.blob
    send_bytes(blob.download, blob.content_type, disposition: blob.content_type == "application/pdf" ? "attachment" : "inline", name: "file")
  end

  private

  def set_stored_file
    @stored_file = StoredFile.where(state: "ready").find_signed(params[:id], purpose: :stored_file)
    not_found unless @stored_file
  end

  # Written by hand, not through ActiveStorage::Streaming, which would send the file's own name and turn on ActionController::Live.
  def send_bytes(bytes, type, disposition:, name:)
    response.headers["Cache-Control"] = "private, no-store"
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Content-Disposition"] = ActionDispatch::Http::ContentDisposition.format(disposition:, filename: "#{name}.#{EXTENSIONS.fetch(type, "bin")}")
    response.headers["Content-Length"] = bytes.bytesize.to_s
    response.content_type = type
    response.charset = false
    self.response_body = [ bytes ]
  end

  def not_found = head(:not_found)
end
