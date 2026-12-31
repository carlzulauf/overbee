require "rails_helper"
require Rails.root.join("db/migrate/20261231000000_add_sub_agents_to_chats")

# Migrations that rebuild a table others' foreign keys cascade from, on a
# database of their own
RSpec.describe ForeignKeysOffForRebuilds do
  # Or each connection here would be in a transaction from the start
  self.use_transactional_tests = false

  let(:pool_owner) do
    stub_const("RebuildsRecord", Class.new(ActiveRecord::Base) { self.abstract_class = true })
  end
  let(:connection) { pool_owner.lease_connection }

  before do
    pool_owner.establish_connection(adapter: "sqlite3", database: ":memory:")
    connection.create_table(:chats) { it.string :title }
    connection.create_table(:messages) { it.references :chat, foreign_key: {on_delete: :cascade} }
    connection.create_table(:queued_messages) { it.references :chat, foreign_key: {on_delete: :cascade} }
    connection.execute("INSERT INTO chats (id) VALUES (1)")
    connection.execute("INSERT INTO messages (chat_id) VALUES (1), (1)")
  end

  after { pool_owner.remove_connection }

  def messages = connection.select_value("SELECT count(*) FROM messages")

  # As the migrator runs one: in a transaction, unless it opts out
  def migrate(migration)
    migration = migration.new
    run = -> { ActiveRecord::Migration.suppress_messages { migration.exec_migration(connection, :up) } }
    migration.disable_ddl_transaction ? run.call : connection.transaction { run.call }
  end

  it "keeps messages when sub-agents are added to chats" do
    migrate(AddSubAgentsToChats)
    expect(messages).to eq(2)
    expect(connection.column_exists?(:chats, :parent_id)).to be(true)
  end

  it "refuses a rebuild in a transaction that would delete other tables' rows" do
    migration = Class.new(ActiveRecord::Migration[8.1]) do
      def change = add_reference(:chats, :parent, foreign_key: {to_table: :chats})
    end
    expect { migrate(migration) }.to raise_error(described_class::Error, /rows of messages, .*disable_ddl_transaction!/)
    expect(messages).to eq(2)
  end

  it "allows one when there are no rows to lose" do
    connection.execute("DELETE FROM messages")
    migration = Class.new(ActiveRecord::Migration[8.1]) { def change = change_column_null(:chats, :title, true) }
    expect { migrate(migration) }.not_to raise_error
  end
end
