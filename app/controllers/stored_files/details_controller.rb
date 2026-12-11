module StoredFiles
  # A file's owner chooses which of its details anyone else sees, and writes its description; anyone else gets not found.
  # See /docs/developer/stored-files.
  class DetailsController < ApplicationController
    before_action :set_stored_file
    rescue_from Pundit::NotAuthorizedError, with: :not_found

    def show
      authorize @stored_file, :update?
    end

    def update
      authorize @stored_file

      params.key?(:stored_file) ? describe : show_or_hide
      redirect_to stored_file_details_path(params[:stored_file_id]), status: :see_other
    end

    private

    def set_stored_file
      @stored_file = StoredFile.find_signed(params[:stored_file_id], purpose: :stored_file)
      not_found unless @stored_file
    end

    def describe
      @stored_file.update!(description: StoredFile::Details.text(params.expect(stored_file: [ :description ])[:description]))
    end

    # Only a detail the file has and Details names; any other name changes nothing.
    def show_or_hide
      field = params[:detail].to_s
      return unless StoredFile::Details::FIELDS.include?(field) && @stored_file.details.to_h.key?(field)

      params[:shown] == "true" ? @stored_file.show_detail!(field, by: Current.user) : @stored_file.hide_detail!(field, by: Current.user)
    end

    def not_found = head(:not_found)
  end
end
