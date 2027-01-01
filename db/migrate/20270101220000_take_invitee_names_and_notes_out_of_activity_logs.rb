class TakeInviteeNamesAndNotesOutOfActivityLogs < ActiveRecord::Migration[8.2]
  # Each batch commits by itself, so other writes get their turn; a run that stopped halfway can be run again.
  disable_ddl_transaction!

  # A model of its own, because ActivityLog's rows are read-only once saved.
  class MigrationActivityLog < ActiveRecord::Base
    self.table_name = "activity_logs"
  end

  BATCH_SIZE = 500

  def up
    MigrationActivityLog
      .where(trackable_type: "Invitation")
      .where("json_type(metadata, '$.changes.invitee_name') IS NOT NULL OR json_type(metadata, '$.changes.note') IS NOT NULL")
      .in_batches(of: BATCH_SIZE) do |batch|
        batch.update_all("metadata = json_remove(metadata, '$.changes.invitee_name', '$.changes.note')")
      end
  end

  def down; end
end
