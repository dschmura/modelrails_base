class StoredFile < ApplicationRecord
  # A stored file taken up by its holder: claimed, released or copied. See /docs/developer/stored-files.
  module Holding
    extend ActiveSupport::Concern

    class NotClaimable < StandardError; end

    # One guarded write, so two saves can never both claim it; the job is enqueued once the surrounding transaction commits.
    def claim!(holder:)
      claimed = StoredFile.where(id:, holder_id: nil, state: "waiting")
                          .update_all(holder_type: holder.class.polymorphic_name, holder_id: holder.id, state: "processing", updated_at: Time.current)
      raise NotClaimable, "stored file #{id} is held or not waiting" if claimed.zero?

      reload
      ProcessJob.perform_later(self, revision)
    end

    # Nothing holds it any more. Active Storage purges the blobs later, in its own jobs.
    def release! = destroy!
  end
end
