class TakeInviteeNamesAndNotesOutOfActivityLogs < ActiveRecord::Migration[8.2]
  # Each batch commits by itself, so other writes get their turn; a run that stopped halfway can be run again.
  disable_ddl_transaction!

  # Relation-level, because ActivityLog rows are read-only: this removes two private values
  # the app should never have copied, and the log stays closed to the rest of the code.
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
