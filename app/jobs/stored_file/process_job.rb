class StoredFile::ProcessJob < ApplicationJob
  queue_as :stored_files
  limits_concurrency to: 1, key: ->(stored_file, _revision) { stored_file }, duration: StoredFile::STUCK_AFTER
  discard_on ActiveJob::DeserializationError
  # Each retry_on keeps its own count, so one enqueue runs up to six times, about 13 minutes of waits, inside STUCK_AFTER.
  # See /docs/developer/stored-files.
  retry_on HotCell::TransientFailure, wait: :polynomially_longer, attempts: 5 do |job, _error|
    stored_file, revision = job.arguments
    stored_file.fail_unavailable!(revision)
  end

  # One retry after a wait, served behind fresh uploads (Solid Queue runs the lower number first; a fresh job is 0).
  retry_on StoredFile::Processing::SlowDrawing, wait: 5.minutes, attempts: 2, priority: 10 do |job, error|
    stored_file, revision = job.arguments
    Rails.error.report(error, handled: true, severity: :warning, context: { stored_file_id: stored_file.id }, source: "stored_file.process")
    stored_file.fail_slow!(revision)
  end

  def perform(stored_file, revision)
    stored_file.process(revision)
  end
end
