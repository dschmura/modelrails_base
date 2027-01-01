# Batched delete_all: SQLite serializes writers; no destroy callbacks or cascades.
# See /docs/developer/architecture (Concurrency).
class MagicLinkTokensSweepJob < ApplicationJob
  queue_as :low

  # Long after a link stops working: MagicLinkReplayable reads used rows to greet someone who
  # opens an old link while signed in.
  GRACE = 30.days

  def perform
    MagicLinkToken.where(expires_at: ...GRACE.ago).in_batches(of: 100, &:delete_all)
  end
end
