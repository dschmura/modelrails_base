class StoredFile::ProcessJob < ApplicationJob
  queue_as :stored_files
  limits_concurrency to: 1, key: ->(stored_file, _revision) { stored_file }, duration: StoredFile::STUCK_AFTER
  discard_on ActiveJob::DeserializationError
  # Four waits totalling six to seven minutes, inside STUCK_AFTER with room for the runs. See /docs/developer/stored-files.
  retry_on HotCell::TransientFailure, wait: :polynomially_longer, attempts: 5 do |job, _error|
    stored_file, revision = job.arguments
    stored_file.fail_unavailable!(revision)
  end

  # One retry, after a wait for a burst of slow drawings to drain, well inside STUCK_AFTER. See /docs/developer/stored-files.
  retry_on StoredFile::Processing::SlowDrawing, wait: 5.minutes, attempts: 2 do |job, _error|
    stored_file, revision = job.arguments
    stored_file.fail_slow!(revision)
  end

  def perform(stored_file, revision)
    stored_file.process(revision)
  end
end
