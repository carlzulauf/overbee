# Machines move from config/hosts.yml into the database, which that file now
# only seeds
class CreateHosts < ActiveRecord::Migration[8.1]
  class SeedHost < ActiveRecord::Base
    self.table_name = "hosts"
  end

  def up
    create_table :hosts do |t|
      t.string :name, null: false
      t.string :ssh
      t.boolean :enabled, null: false, default: true
      t.timestamps
    end
    add_index :hosts, :name, unique: true

    SeedHost.reset_column_information
    Rails.application.config_for(:hosts).each { |config| SeedHost.create!(config.slice(:name, :ssh)) }
  end

  def down
    drop_table :hosts
  end
end
