class StoredFile::RehomeJob < ApplicationJob
  def perform
    StoredFile.legacy_bodies.order(:id).pluck(:record_id).each { |document_id| rehome(document_id) }
  end

  private

  # The re-home and the rewrite commit together: rehome_blob! takes no lock, so two runs can't make two files. See /docs/developer/stored-files.
  def rehome(document_id)
    Document.transaction do
      document = Document.find(document_id)
      fragment = ActionText::Fragment.wrap(document.body.body.to_html)
      fragment.find_all(ActionText::Attachment.tag_name).each { |node| rewrite(node, document) }
      document.update!(body: fragment.to_html)
    end
  rescue StandardError => error
    Rails.error.report(error, context: { document_id: })
  end

  # A blob re-homing refuses keeps its node, and its document stays counted in legacy_rows_remaining.
  def rewrite(node, document)
    blob = StoredFile.legacy_blob(node) or return
    node["sgid"] = StoredFile.rehome_blob!(blob, holder: document).attachable_sgid
    Document::NODE_ATTRIBUTES_STRIPPED.each { |name| node.remove_attribute(name) }
  rescue StoredFile::Rehoming::NotRehomable
    nil
  end
end
