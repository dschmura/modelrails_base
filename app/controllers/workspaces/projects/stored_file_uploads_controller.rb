module Workspaces
  module Projects
    # Lexxy's direct-upload target: the browser gets a waiting stored file's ids, never the blob's. See /docs/developer/stored-files.
    class StoredFileUploadsController < DirectUploadsController
      include WorkspaceScoped
      include ProjectScoped

      CONTENT_TYPES = ApplicationRecord::IMAGE_CONTENT_TYPES + %w[application/pdf]

      # What the editor reads to refuse a file before it uploads; see /docs/developer/stored-files.
      def self.editor_limits = { types: CONTENT_TYPES, image: StoredFiles.config.image[:size], pdf: StoredFiles.config.pdf[:size] }

      def create
        authorize Resource.new(project: @project), :create?
        super
      end

      private

      def allowed_content_types = CONTENT_TYPES

      def max_byte_size = StoredFiles.config[kind.to_sym][:size]

      def kind = params.dig(:blob, :content_type) == "application/pdf" ? "pdf" : "image"

      # The blob is identified and analyzed up front: attaching would otherwise read bytes the browser has not PUT yet.
      def blob_args
        @stored_file_blob_args ||= super.merge(filename: "upload", metadata: { identified: true, analyzed: true })
      end

      def direct_upload_json(blob)
        stored_file = StoredFile.create!(state: "waiting", kind:, uploader: Current.user, workspace: @workspace, upload: blob)
        signed_id = stored_file.signed_id(purpose: :stored_file)
        super.merge("attachable_sgid" => stored_file.attachable_sgid, "signed_id" => signed_id,
                    "url" => stored_file_preview_path(signed_id))
      end
    end
  end
end
