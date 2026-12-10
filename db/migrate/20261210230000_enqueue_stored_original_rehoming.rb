# A fork step: moves older avatar and logo originals onto stored files, once. See /docs/developer/stored-files.
# The job is looked up by name, so replaying migrations from zero still runs after it is renamed or removed.
class EnqueueStoredOriginalRehoming < ActiveRecord::Migration[8.2]
  def up
    "StoredFile::RehomeOriginalsJob".safe_constantize&.perform_later if legacy_original?
  end

  def down; end

  private

  # A replay from zero has no original and no Solid Queue tables, so it enqueues nothing.
  def legacy_original?
    select_value(<<~SQL.squish).present?
      SELECT 1 FROM active_storage_attachments
      WHERE (record_type = 'User' AND name = 'avatar_original') OR (record_type = 'Workspace' AND name = 'logo_original') LIMIT 1
    SQL
  end
end
