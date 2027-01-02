class AddSettingsToPolicyVersions < ActiveRecord::Migration[8.2]
  def change
    add_column :policy_versions, :settings, :json, null: false, default: {}
  end
end
