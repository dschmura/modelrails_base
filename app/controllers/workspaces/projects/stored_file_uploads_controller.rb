module Workspaces
  module Projects
    # Lexxy's direct-upload target: the browser gets a waiting stored file's ids, never the blob's. See /docs/developer/stored-files.
    class StoredFileUploadsController < DirectUploadsController
      include WorkspaceScoped
      include ProjectScoped

      def create
        authorize Resource.new(project: @project), :create?
        super
      end

      private

      # PDFs take the plain blob path, capped at 10 MB, until PDFs are cleaned.
      def allowed_content_types = ApplicationRecord::IMAGE_CONTENT_TYPES + %w[application/pdf]

      def max_byte_size = pdf? ? 10.megabytes : StoredFiles.config.image[:size]

      def pdf? = params.dig(:blob, :content_type) == "application/pdf"

      # The blob is identified and analyzed up front: attaching would otherwise read bytes the browser has not PUT yet.
      def blob_args
        return super if pdf?

        @stored_file_blob_args ||= super.merge(filename: "upload", metadata: { identified: true, analyzed: true })
      end

      def direct_upload_json(blob)
        return super if pdf?

        stored_file = StoredFile.create!(state: "waiting", kind: "image", uploader: Current.user, workspace: @workspace, upload: blob)
        signed_id = stored_file.signed_id(purpose: :stored_file)
        super.merge("attachable_sgid" => stored_file.attachable_sgid, "signed_id" => signed_id,
                    "url" => stored_file_preview_path(signed_id))
      end
    end
  end
end
