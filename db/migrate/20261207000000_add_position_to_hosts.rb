# Where a machine is on the dashboard, which can be moved up or down
# (Host#move!). Machines start in the order they were added.
class AddPositionToHosts < ActiveRecord::Migration[8.1]
  def up
    add_column :hosts, :position, :integer, default: 0, null: false
    execute "UPDATE hosts SET position = (SELECT COUNT(*) FROM hosts AS earlier WHERE earlier.id < hosts.id)"
  end

  def down
    remove_column :hosts, :position
  end
end
