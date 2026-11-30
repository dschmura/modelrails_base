class CreateCodeOfConductAcceptances < ActiveRecord::Migration[8.1]
  def change
    create_table :code_of_conduct_acceptances do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :version, null: false
      t.datetime :created_at, null: false
    end

    add_index :code_of_conduct_acceptances, %i[user_id version], unique: true
  end
end
