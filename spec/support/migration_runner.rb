# frozen_string_literal: true

# Runs the described migration upward, quietly, for the migration specs.
module MigrationRunner
  def run_up
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(:up) }
  end
end
