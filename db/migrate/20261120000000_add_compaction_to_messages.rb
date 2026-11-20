# A chat compacted: the messages before a compaction are kept, shown and
# searchable, but marked compacted, so the model's given the compaction's
# summary in their place. A compaction's instructions are what I added to
# /compact, if anything.
class AddCompactionToMessages < ActiveRecord::Migration[8.1]
  def change
    add_column :messages, :compacted, :boolean, default: false, null: false
    add_column :messages, :instructions, :text
  end
end
