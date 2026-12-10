class StoredFile::RehomeOriginalsJob < ApplicationJob
  queue_as :low

  BATCH_SIZE = 100
  PASS_WAIT = StoredFile::RehomeJob::PASS_WAIT
  ORIGINALS = { User.polymorphic_name => "avatar_original", Workspace.polymorphic_name => "logo_original" }.freeze

  # Avatar and logo originals still kept as Active Storage attachments from before stored files.
  def self.legacy_originals = ORIGINALS.map { |record_type, name| ActiveStorage::Attachment.where(record_type:, name:) }.reduce(:or)

  def self.legacy_originals_remaining = legacy_originals.count

  # The cursor is the last attachment reached; `waiting` says an earlier batch of this pass left a file still processing.
  def perform(cursor = nil, waiting = false)
    batch = self.class.legacy_originals.where(id: (cursor.to_i + 1)..).order(:id).limit(BATCH_SIZE).to_a
    waiting = batch.map { |attachment| rehome(attachment) }.any? || waiting
    if batch.size == BATCH_SIZE then self.class.perform_later(batch.last.id, waiting)
    elsif waiting then self.class.set(wait: PASS_WAIT).perform_later
    end
  end

  private

  # Purged only once its stored file is ready, so a file processing refuses never loses the original. Answers whether it waits.
  def rehome(attachment)
    stored_file = attachment.record.transaction { rehomed_file(attachment) || rehome_onto(attachment) }
    return stored_file.state.in?(%w[waiting processing]) unless stored_file.state == "ready"

    attachment.purge
    false
  end

  def rehomed_file(attachment)
    attachment.record.stored_files.find { |stored_file| stored_file.details.to_h["rehomed_from_blob_id"] == attachment.blob_id }
  end

  # An avatar is its user's own picture; nobody recorded which admin uploaded a logo, so its original goes to nobody.
  def rehome_onto(attachment)
    holder = attachment.record
    blob = attachment.blob
    crop = blob.metadata["crop"]
    stored_file = StoredFile.create!(holder:, uploader: (holder if holder.is_a?(User)), workspace: (holder if holder.is_a?(Workspace)),
                                     kind: "image", state: "processing", edits: crop.is_a?(Hash) ? { "crop" => crop } : {},
                                     details: { "rehomed_from_blob_id" => blob.id },
                                     upload: { io: StringIO.new(blob.download), filename: "upload", content_type: blob.content_type,
                                               identify: false, metadata: { identified: true, analyzed: true } })
    StoredFile::ProcessJob.perform_later(stored_file, stored_file.revision)
    stored_file
  end
end
