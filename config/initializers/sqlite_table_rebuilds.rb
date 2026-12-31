# SQLite can't add a foreign key to a table, or change most of its columns,
# so Rails copies the table, drops it and renames the copy (alter_table).
# Dropping it deletes its rows first, and so, where another table's foreign
# key to it says ON DELETE CASCADE, that table's rows. Rails turns foreign
# keys off for that, but SQLite ignores that in a transaction, which
# migrations run in. AddSubAgentsToChats deleted every message in
# production that way.
#
# So a rebuild that would delete or change other tables' rows is refused,
# before it's touched anything. The migration needs disable_ddl_transaction!.
module ForeignKeysOffForRebuilds
  class Error < ActiveRecord::MigrationError; end

  private

  def alter_table(table_name, ...)
    if transaction_open? && query_value("PRAGMA foreign_keys") == 1 && (tables = tables_changed_by_dropping(table_name)).any?
      raise Error, "Changing #{table_name} this way rebuilds it, which in a transaction would delete or change rows of " \
        "#{tables.to_sentence}, whose foreign keys to it cascade. Add disable_ddl_transaction! to the migration."
    end
    super
  end

  # Those with rows, and a foreign key to the table that does something on delete
  def tables_changed_by_dropping(table_name)
    (tables - [table_name.to_s]).select do |table|
      foreign_keys(table).any? { it.to_table == table_name.to_s && it.on_delete } &&
        query_value("SELECT EXISTS (SELECT 1 FROM #{quote_table_name(table)})") == 1
    end
  end
end

ActiveSupport.on_load(:active_record_sqlite3adapter) { prepend ForeignKeysOffForRebuilds }
