# frozen_string_literal: true

# A rich-text field's direct-upload route: a subclass authorizes in `create` and defines a private `upload_workspace`.
# See /docs/developer/stored-files.
class RichTextUploadsController < DirectUploadsController
  SVG_CONTENT_TYPE = "image/svg+xml"
  CONTENT_TYPES = ApplicationRecord::IMAGE_CONTENT_TYPES + %w[application/pdf] + [ SVG_CONTENT_TYPE ]

  # What the editor reads to refuse a file before it uploads; see /docs/developer/stored-files.
  def self.editor_limits
    { types: CONTENT_TYPES, image: StoredFiles.config.image[:size], pdf: StoredFiles.config.pdf[:size],
      svg: StoredFiles.config.svg[:size] }
  end

  def create
    verify_authorized
    @holding_workspace = upload_workspace or raise "#{self.class}#upload_workspace answered no workspace"
    super
  end

  private

  def upload_workspace
    raise NotImplementedError, "#{self.class} must define upload_workspace, the workspace its uploads belong to"
  end

  def allowed_content_types = CONTENT_TYPES

  def max_byte_size = StoredFiles.config[declared_svg? ? :svg : kind.to_sym][:size]

  def declared_svg? = params.dig(:blob, :content_type) == SVG_CONTENT_TYPE

  def kind = params.dig(:blob, :content_type) == "application/pdf" ? "pdf" : "image"

  # The blob is identified and analyzed up front: attaching would otherwise read bytes the browser has not PUT yet.
  def blob_args
    @stored_file_blob_args ||= super.merge(filename: "upload", metadata: { identified: true, analyzed: true })
  end

  def direct_upload_json(blob)
    stored_file = StoredFile.create!(state: "waiting", kind:, uploader: Current.user, workspace: @holding_workspace,
                                     upload: blob)
    signed_id = stored_file.signed_id(purpose: :stored_file)
    super.merge("attachable_sgid" => stored_file.attachable_sgid, "signed_id" => signed_id,
                "url" => stored_file_preview_path(signed_id))
  end
end
