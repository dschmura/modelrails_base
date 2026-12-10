class StoredFile < ApplicationRecord
  # A rich text's bare blob from before stored files, taken onto a stored file its document holds. See /docs/developer/stored-files.
  module Rehoming
    extend ActiveSupport::Concern

    class NotRehomable < StandardError; end

    # What the document upload route takes. Any other blob, an SVG included, is left a bare blob, as before.
    KINDS = ApplicationRecord::IMAGE_CONTENT_TYPES.index_with("image").merge("application/pdf" => "pdf").freeze

    class_methods do
      # One stored file per blob and holder, so the job and a save posting the old node again never make a second.
      def rehome_blob!(blob, holder:, uploader:)
        raise NotRehomable, "blob #{blob.id} is #{blob.content_type}, neither an image nor a PDF" unless KINDS.key?(blob.content_type)

        transaction do
          rehomed_from(blob, holder) || rehome(blob, holder:, uploader:)
        end
      end

      private

      # The blob's id sits in the file's details beside its name: no column to migrate, and never a detail anyone is shown.
      def rehomed_from(blob, holder) = where(holder:).find { |stored_file| stored_file.details.to_h["rehomed_from_blob_id"] == blob.id }

      def rehome(blob, holder:, uploader:)
        stored_file = create!(uploader:, workspace: holder.resource.project.workspace, holder:, kind: KINDS[blob.content_type], state: "processing",
                              details: { "filename" => blob.filename.to_s, "rehomed_from_blob_id" => blob.id },
                              upload: { io: StringIO.new(blob.download), filename: "upload", content_type: blob.content_type })
        ProcessJob.perform_later(stored_file, stored_file.revision)
        stored_file
      end
    end
  end
end
