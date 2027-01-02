# The rbbot CLI's sign-ins: a token for each machine it's signed in on,
# kept by its digest, and the logins it asks me to approve in the browser
# to get one (see doc/completed/rbbot-cli.md)
class CreateCliTokensAndLogins < ActiveRecord::Migration[8.1]
  def change
    create_table :cli_tokens do |t|
      t.references :user, null: false, foreign_key: true
      t.string :machine, null: false
      t.string :token_digest, null: false, index: {unique: true}
      t.datetime :last_used_at
      t.timestamps
    end

    create_table :cli_logins do |t|
      t.string :code, null: false, index: {unique: true}
      t.string :secret_digest, null: false, index: {unique: true}
      t.string :machine, null: false
      t.references :user, foreign_key: true
      t.datetime :approved_at
      t.datetime :expires_at, null: false
      t.timestamps
    end
  end
end
