class AddContentPolicyAcceptedAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :content_policy_accepted_at, :datetime
  end
end
