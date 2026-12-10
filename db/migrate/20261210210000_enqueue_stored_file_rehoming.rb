# A fork step: moves older documents' images and PDFs onto stored files, once. See /docs/developer/stored-files.
# The job is looked up by name, so replaying migrations from zero still runs after it is renamed or removed.
class EnqueueStoredFileRehoming < ActiveRecord::Migration[8.2]
  def up
    "StoredFile::RehomeJob".safe_constantize&.perform_later if document_bodies?
  end

  def down; end

  private

  # A database migrated from zero has no document and no job queue yet, so it enqueues nothing.
  def document_bodies?
    select_value("SELECT 1 FROM action_text_rich_texts WHERE record_type = 'Document' AND name = 'body' LIMIT 1").present?
  end
end
