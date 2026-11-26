# Machines move from config/hosts.yml into the database. The file copied its
# machines in here when this ran; it's gone, and a new database starts with
# this machine instead (Host.ensure_this_machine!).
class CreateHosts < ActiveRecord::Migration[8.1]
  def up
    create_table :hosts do |t|
      t.string :name, null: false
      t.string :ssh
      t.boolean :enabled, null: false, default: true
      t.timestamps
    end
    add_index :hosts, :name, unique: true
  end

  def down
    drop_table :hosts
  end
end
