class StoredFile::RehomeJob < ApplicationJob
  def perform
    StoredFile.legacy_bodies.pluck(:record_id).each { |document_id| rehome(Document.find(document_id)) }
  end

  private

  def rehome(document)
    fragment = ActionText::Fragment.wrap(document.body.body.to_html)
    fragment.find_all(ActionText::Attachment.tag_name).each do |node|
      blob = StoredFile.legacy_blob(node) or next
      node["sgid"] = StoredFile.rehome_blob!(blob, holder: document).attachable_sgid
      Document::NODE_ATTRIBUTES_STRIPPED.each { |name| node.remove_attribute(name) }
    end
    document.update!(body: fragment.to_html)
  end
end
