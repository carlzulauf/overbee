class CreateUsersAndSessions < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :sub, null: false, index: { unique: true }
      t.string :name
      t.string :email
      t.string :role, null: false
      t.datetime :last_signed_in_at
      t.timestamps
    end

    create_table :sessions do |t|
      t.references :user, null: false, foreign_key: true
      t.text :access_token
      t.text :refresh_token
      t.datetime :expires_at
      t.datetime :checked_at, null: false
      t.string :ip_address
      t.string :user_agent
      t.timestamps
    end
  end
end
