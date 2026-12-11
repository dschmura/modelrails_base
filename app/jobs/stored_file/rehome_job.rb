class StoredFile::RehomeJob < ApplicationJob
  queue_as :low

  BATCH_SIZE = 100
  # Long enough for the stored_files worker to clean a pass's files, well inside the half hour after which one is failed as stuck.
  PASS_WAIT = 5.minutes
  # The deploy that enqueues the first pass still has the old container serving, which has no such job to run.
  DEPLOY_WAIT = 10.minutes

  # The cursor is the last body reached; `waiting` says an earlier batch of this pass left a node on a file still processing.
  def perform(cursor = nil, waiting = false)
    batch = StoredFile.legacy_bodies.where(id: (cursor.to_i + 1)..).order(:id).limit(BATCH_SIZE).pluck(:id, :record_id)
    waiting = batch.map { |_body_id, document_id| rehome(document_id) }.any? || waiting
    if batch.size == BATCH_SIZE then self.class.perform_later(batch.last.first, waiting)
    elsif waiting then self.class.set(wait: PASS_WAIT).perform_later
    end
  end

  private

  # The re-home and the rewrite commit together: rehome_blob! takes no lock, so two runs can't make two files. See /docs/developer/stored-files.
  def rehome(document_id)
    Document.transaction do
      document = Document.find(document_id)
      fragment = ActionText::Fragment.wrap(document.body.body.to_html)
      outcomes = fragment.find_all(ActionText::Attachment.tag_name).map { |node| rewrite(node, document) }
      document.update!(body: fragment.to_html) if outcomes.include?(:rewritten)
      outcomes.include?(:waiting)
    end
  rescue StandardError => error
    Rails.error.report(error, context: { document_id: })
    false
  end

  # Only a ready file takes the node, so the blob outlives a file processing refuses. A refused blob keeps its node for good.
  def rewrite(node, document)
    blob = StoredFile.legacy_blob(node) or return
    stored_file = StoredFile.rehome_blob!(blob, holder: document)
    return :waiting if stored_file.state.in?(%w[waiting processing])
    return unless stored_file.state == "ready"

    node["sgid"] = stored_file.attachable_sgid
    Document::NODE_ATTRIBUTES_STRIPPED.each { |name| node.remove_attribute(name) }
    :rewritten
  rescue StoredFile::Rehoming::NotRehomable
    nil
  end
end
