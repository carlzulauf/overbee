# The domains whose images and players the chat loads by itself, rather than
# asking me first (see TrustedMediaHost), with the defaults in an existing
# database, as db/seeds.rb puts them in a new one
class CreateTrustedMediaHosts < ActiveRecord::Migration[8.1]
  def change
    create_table :trusted_media_hosts do |t|
      t.string :domain, null: false
      t.timestamps
      t.index :domain, unique: true
    end

    reversible do |direction|
      direction.up { TrustedMediaHost.reset_column_information && TrustedMediaHost.add_defaults }
    end
  end
end
