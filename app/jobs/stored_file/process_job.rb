class StoredFile::ProcessJob < ApplicationJob
  def perform(stored_file, revision)
    stored_file.process(revision)
  end
end
