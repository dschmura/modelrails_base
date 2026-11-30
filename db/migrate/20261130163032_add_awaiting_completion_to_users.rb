class AddAwaitingCompletionToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :awaiting_completion, :boolean, default: false, null: false
  end
end
