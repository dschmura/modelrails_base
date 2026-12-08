# Included into Active Storage's stock blob and representation controllers: a blob a stored file holds, or a variant
# of one, is not found there, and only /files serves it. See /docs/developer/stored-files.
module RefusesStoredFileBlobs
  extend ActiveSupport::Concern

  included do
    representing = private_method_defined?(:set_representation)
    # Refused before the stock controller processes a variant, so a refusal never makes one.
    skip_before_action :set_representation if representing
    before_action :refuse_stored_file_blob
    before_action :set_representation if representing
  end

  private

  def refuse_stored_file_blob
    head :not_found if ActiveStorage::Attachment.exists?(blob_id: blob_and_sources, record_type: "StoredFile")
  end

  # The blob, and when it is a variant's image, the blob that variant was made from.
  def blob_and_sources
    variants = ActiveStorage::Attachment.where(blob_id: @blob.id, record_type: "ActiveStorage::VariantRecord").select(:record_id)
    [ @blob.id, *ActiveStorage::VariantRecord.where(id: variants).pluck(:blob_id) ]
  end
end
