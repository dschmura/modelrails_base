class StoredFile < ApplicationRecord
  # A stored file's way from upload to ready. See /docs/developer/stored-files.
  module Processing
    extend ActiveSupport::Concern

    class NotWaiting < StandardError; end

    STUCK_AFTER = 30.minutes

    included do
      scope :stuck, -> { where(state: "processing", updated_at: ...STUCK_AFTER.ago) }
    end

    # The revision the job is enqueued with: it writes nothing once an edit has moved it on.
    def begin_processing!
      moved = StoredFile.where(id:, state: "waiting").update_all(state: "processing", updated_at: Time.current)
      raise NotWaiting, "stored file #{id} is not waiting" if moved.zero?

      reload.revision
    end

    def bump_revision! = increment!(:revision, touch: true)

    # The lowest of the kind's ceiling in config/stored_files.yml and the holder's own limit.
    def limit_for(key)
      [ StoredFiles.config[kind.to_sym][key], holder&.stored_file_limits&.dig(kind.to_sym, key) ].compact.min
    end
  end
end
