# A Claude server is a subscription signed in to the claude CLI: a config
# directory rather than a URL, so a server's URL can be left out. Its
# account, as `claude auth status` last said, is kept for its page, and so
# are the rate limit windows its replies report.
class AddClaudeToModelServers < ActiveRecord::Migration[8.1]
  def change
    change_table :model_servers do |t|
      t.string :config_dir
      t.json :account
      t.json :usage_limits
      t.datetime :usage_limits_at
    end
    change_column_null :model_servers, :base_url, true
  end
end
