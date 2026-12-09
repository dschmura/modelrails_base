class Document < ApplicationRecord
  # A save decides each stored file the body names: claimed, kept, copied, dropped or refused. See /docs/developer/stored-files.
  module Writing
    extend ActiveSupport::Concern

    def write(html, by:, workspace:)
      fragment = ActionText::Fragment.wrap(html)
      named = stored_files_named(fragment)

      save! if new_record?
      named.values.uniq.reject { |stored_file| held?(stored_file) }.each { |stored_file| stored_file.claim!(holder: self) }
      named.each_key { |node| strip(node) }
      self.body = fragment.to_html
      save!
      self
    end

    private

    def stored_files_named(fragment)
      ids = fragment.find_all(ActionText::Attachment.tag_name).to_h { |node| [ node, stored_file_id(node["sgid"]) ] }.compact
      stored_files = StoredFile.where(id: ids.values).index_by(&:id)
      ids.transform_values { |id| stored_files[id] }.compact
    end

    def stored_file_id(sgid)
      global_id = SignedGlobalID.parse(sgid, for: ActionText::Attachable::LOCATOR_NAME)
      global_id.model_id.to_i if global_id&.model_name == StoredFile.name
    end

    def held?(stored_file) = stored_file.holder_type == Document.polymorphic_name && stored_file.holder_id == id

    def strip(node) = StoredFile::NODE_ATTRIBUTES_STRIPPED.each { |name| node.remove_attribute(name) }
  end
end
