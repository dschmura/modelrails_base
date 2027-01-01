class CreatePolicyVersions < ActiveRecord::Migration[8.2]
  def change
    create_table :policy_versions do |t|
      t.string :policy, null: false
      t.integer :number, null: false
      t.datetime :published_at, null: false
      t.datetime :agreement_since
      t.references :publisher, foreign_key: { to_table: :users, on_delete: :nullify }
      t.text :publisher_name
      t.timestamps
      # The long columns go last, so the ones above can be read without them.
      t.json :sections, null: false
      t.json :facts, null: false, default: {}
      t.text :note

      t.index [ :policy, :number ], unique: true
    end
  end
end
