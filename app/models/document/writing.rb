class Document < ApplicationRecord
  # A save decides each stored file the body names: claimed, kept, copied, dropped or refused. See /docs/developer/stored-files.
  module Writing
    extend ActiveSupport::Concern

    REFUSED_BEFORE_WRITING = %i[file_from_another_workspace file_not_visible].freeze
    # What a stored file's node never keeps: the file says these itself, to whoever may see it.
    NODE_ATTRIBUTES_STRIPPED = %w[url filename filesize].freeze

    def write(html, by:, workspace:)
      fragment = ActionText::Fragment.wrap(html)
      named = stored_files_named(fragment)
      decided = named.values.uniq.index_with { |stored_file| decision(stored_file, by:, workspace:) }
      return refuse(decided.values & REFUSED_BEFORE_WRITING) if decided.values.intersect?(REFUSED_BEFORE_WRITING)

      transaction do
        save! if new_record?
        claim_waiting(decided)
        release_unnamed(decided)
        copies = copy_held_elsewhere(decided, workspace:)
        rewrite(named, decided, copies)
        self.body = fragment.to_html
        save!
      end
      self
    rescue StoredFile::Holding::NotCopyable
      refuse([ :file_not_ready ])
    rescue StoredFile::Holding::NotClaimable
      refuse([ :file_changed ])
    end

    private

    def claim_waiting(decided) = decided.each { |stored_file, verb| stored_file.claim!(holder: self) if verb == :claim }

    def release_unnamed(decided)
      named_ids = decided.filter_map { |stored_file, verb| stored_file.id if verb.in?(%i[keep claim]) }
      stored_files.where.not(id: named_ids).find_each(&:release!)
    end

    # Each copy, by the file it came from, so the node naming that file can name the copy.
    def copy_held_elsewhere(decided, workspace:)
      decided.filter_map { |stored_file, verb| [ stored_file, stored_file.copy_for(holder: self, workspace:) ] if verb == :copy }.to_h
    end

    def rewrite(named, decided, copies)
      named.each do |node, stored_file|
        next node.remove if decided[stored_file] == :drop

        named_now = copies.fetch(stored_file, stored_file)
        node["sgid"] = named_now.attachable_sgid unless stored_file_id(node["sgid"]) == named_now.id
        strip(node)
      end
    end

    def stored_files_named(fragment)
      nodes = fragment.find_all(ActionText::Attachment.tag_name)
      rehomed = rehomed_files_for(nodes)
      ids = nodes.to_h { |node| [ node, stored_file_id(node["sgid"]) || rehomed[blob_id(node["sgid"])]&.id ] }.compact
      stored_files = StoredFile.where(id: ids.values).index_by(&:id)
      ids.transform_values { |id| stored_files[id] }
    end

    def stored_file_id(sgid) = model_id(sgid, StoredFile)

    # A form loaded before re-homing posts the blob's node, and the blob may be purged: its id is read from the sgid alone.
    def blob_id(sgid) = model_id(sgid, ActiveStorage::Blob)

    # Only a ready file takes the node, as in the re-homing job. Read only when a node names a blob, since it decrypts each file's details.
    def rehomed_files_for(nodes)
      blob_ids = nodes.filter_map { |node| blob_id(node["sgid"]) }
      return {} if blob_ids.empty?

      stored_files.where(state: "ready").to_h { |stored_file| [ stored_file.details.to_h["rehomed_from_blob_id"], stored_file ] }.slice(*blob_ids)
    end

    def model_id(sgid, model)
      global_id = SignedGlobalID.parse(sgid, for: ActionText::Attachable::LOCATOR_NAME)
      global_id.model_id.to_i if global_id&.model_name == model.name
    end

    # Only another document's figure is copied; an avatar or a logo is refused as not the writer's to reuse.
    def decision(stored_file, by:, workspace:)
      if stored_file.nil? then :drop
      elsif held?(stored_file) then :keep
      elsif stored_file.workspace_id != workspace.id then :file_from_another_workspace
      elsif stored_file.holder_id.nil? then claimable?(stored_file, by) ? :claim : :drop
      elsif stored_file.holder_type == Document.polymorphic_name && stored_file.visible_to?(by) then :copy
      else :file_not_visible
      end
    end

    # Only a stale draft or a forged sgid names someone else's unclaimed upload, so it goes without a word.
    def claimable?(stored_file, by) = stored_file.state == "waiting" && stored_file.uploader_id == by.id

    def refuse(reasons) = tap { reasons.each { |reason| errors.add(:body, reason) } }

    def held?(stored_file) = stored_file.holder_type == Document.polymorphic_name && stored_file.holder_id == id

    def strip(node) = NODE_ATTRIBUTES_STRIPPED.each { |name| node.remove_attribute(name) }
  end
end
