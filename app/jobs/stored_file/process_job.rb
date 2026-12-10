class StoredFile::ProcessJob < ApplicationJob
  queue_as :stored_files
  limits_concurrency to: 1, key: ->(stored_file, _revision) { stored_file }, duration: StoredFile::STUCK_AFTER
  discard_on ActiveJob::DeserializationError
  # Four waits totalling six to seven minutes, inside STUCK_AFTER with room for the runs. See /docs/developer/stored-files.
  retry_on HotCell::TransientFailure, wait: :polynomially_longer, attempts: 5 do |job, _error|
    stored_file, revision = job.arguments
    stored_file.fail_unavailable!(revision)
  end

  def perform(stored_file, revision)
    stored_file.process(revision)
  end
end
