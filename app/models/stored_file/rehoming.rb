class StoredFile < ApplicationRecord
  # A rich text's bare blob from before stored files, taken onto a stored file its document holds. See /docs/developer/stored-files.
  module Rehoming
    extend ActiveSupport::Concern

    KINDS = ApplicationRecord::IMAGE_CONTENT_TYPES.index_with("image").merge("application/pdf" => "pdf").freeze

    class_methods do
      def rehome_blob!(blob, holder:, uploader:)
        transaction do
          stored_file = create!(uploader:, workspace: holder.resource.project.workspace, holder:, kind: KINDS[blob.content_type], state: "processing",
                                upload: { io: StringIO.new(blob.download), filename: "upload", content_type: blob.content_type })
          ProcessJob.perform_later(stored_file, stored_file.revision)
          stored_file
        end
      end
    end
  end
end
