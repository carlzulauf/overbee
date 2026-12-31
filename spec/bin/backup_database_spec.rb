require "rails_helper"

RSpec.describe "bin/backup_database" do
  let(:root) { Dir.mktmpdir("backup-database") }
  let(:database) { File.join(root, "live.sqlite3") }
  let(:backups) { File.join(root, "backups") }

  after { FileUtils.rm_rf(root) }

  def backup = Open3.capture2e(Rails.root.join("bin/backup_database").to_s, database, backups)

  it "copies the database, with what's still in its write-ahead log, and keeps the last 5" do
    live = SQLite3::Database.new(database)
    live.execute("PRAGMA journal_mode = WAL")
    live.execute("CREATE TABLE messages (content)")
    live.execute("INSERT INTO messages VALUES ('kept')")
    FileUtils.mkdir_p(backups)
    old = (1..5).map { File.join(backups, "2020010#{it}-000000.sqlite3") }.each { FileUtils.touch(it) }

    output, status = backup
    expect(status).to be_success, output
    kept = Dir[File.join(backups, "*")].sort
    expect(kept.first(4)).to eq(old.drop(1))
    expect(kept.size).to eq(5)
    expect(SQLite3::Database.new(kept.last).execute("SELECT content FROM messages").flatten).to eq(["kept"])
  ensure
    live&.close
  end

  it "fails, so the deploy stops, when the database can't be read" do
    File.write(database, "not a database" * 100)
    _, status = backup
    expect(status).not_to be_success
  end
end
