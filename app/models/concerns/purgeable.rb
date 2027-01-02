# Deleted records PurgeDeletedRecordsJob may destroy for good. Not for every Discardable: a removed member's row is what lets them back in.
# See /docs/developer/architecture (Deletion).
module Purgeable
  extend ActiveSupport::Concern

  included do
    scope :purgeable, ->(promises = DeletedRetention.promises) { discarded.where(DeletedRetention.due(arel_table[:discarded_at], promises)) }
    scope :kept_forever, -> { discarded.where(DeletedRetention.kept_forever(arel_table[:discarded_at])) }
    scope :staying, -> { kept.or(kept_forever) }
    # Without what goes, or came, with a deleted parent. A model that has a parent says how.
    scope :kept_forever_on_their_own, -> { kept_forever }
  end

  # Whether it was destroyed.
  def purge! = while_purgeable(&:destroy!)

  # A locked workspace may be under review, so nothing in it goes.
  def purge_held? = raise(NotImplementedError, "#{self.class} must define purge_held?")

  private

  # Read again inside the transaction, so one brought back, locked or promised longer since it was found stays.
  def while_purgeable
    transaction do
      current = self.class.purgeable.lock.find_by(id:)
      next false if current.nil? || current.purge_held?

      yield current
      true
    end
  end
end
