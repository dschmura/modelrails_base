# frozen_string_literal: true

# A rich-text field's direct-upload route: a subclass authorizes in `create` and defines a private `upload_workspace`.
# See /docs/developer/stored-files.
class RichTextUploadsController < DirectUploadsController
  SVG_CONTENT_TYPE = "image/svg+xml"
  CONTENT_TYPES = ApplicationRecord::IMAGE_CONTENT_TYPES + %w[application/pdf] + [ SVG_CONTENT_TYPE ]

  # The workspace's size for each file type (the app's, for none), false when off; an SVG is off with the image file type too.
  def self.limits_for(workspace)
    return StoredFiles.config.slice(:image, :pdf, :svg).transform_values { it[:size] } unless workspace

    image = workspace.file_limit(:image, :size)
    { image:, pdf: workspace.file_limit(:pdf, :size), svg: image && workspace.file_limit(:svg, :size) }
  end

  # What the editor reads to refuse a file before it uploads; a file type that is off has no content types and a size of 0.
  def self.editor_limits(workspace = nil)
    limits = limits_for(workspace)
    types = CONTENT_TYPES.select { |type| limits[kind_of(type)] }
    { types:, **limits.transform_values { it || 0 } }
  end

  def self.kind_of(content_type)
    { "application/pdf" => :pdf, SVG_CONTENT_TYPE => :svg }.fetch(content_type, :image)
  end

  def create
    verify_authorized
    @holding_workspace = upload_workspace or raise "#{self.class}#upload_workspace answered no workspace"
    return refuse_file_type_turned_off if CONTENT_TYPES.include?(blob_args[:content_type]) && !file_type_size

    super
  end

  private

  def upload_workspace
    raise NotImplementedError, "#{self.class} must define upload_workspace, the workspace its uploads belong to"
  end

  def allowed_content_types = CONTENT_TYPES

  def max_byte_size = file_type_size

  def file_type_size = self.class.limits_for(@holding_workspace)[self.class.kind_of(blob_args[:content_type])]

  def refuse_file_type_turned_off
    off = self.class.limits_for(@holding_workspace)[:image] ? self.class.kind_of(blob_args[:content_type]) : :image
    render json: { error: t("stored_files.file_type_turned_off", file_type: t("stored_files.limits.file_types.#{off}")) }, status: :unprocessable_content
  end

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
