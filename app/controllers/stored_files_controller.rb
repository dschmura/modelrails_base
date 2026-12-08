# A ready stored file, for whoever its holder lets see it, and a not found for anyone else.
# See /docs/developer/stored-files.
class StoredFilesController < ApplicationController
  before_action :set_stored_file
  rescue_from Pundit::NotAuthorizedError, with: :not_found

  def show
    authorize @stored_file

    send_data @stored_file.file.download, type: @stored_file.file.content_type, disposition: "inline"
  end

  private

  def set_stored_file
    @stored_file = StoredFile.where(state: "ready").find_signed(params[:id], purpose: :stored_file)
    not_found unless @stored_file
  end

  def not_found = head(:not_found)
end
