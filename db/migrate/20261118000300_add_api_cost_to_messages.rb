# What a Claude reply would have cost on the API, in US dollars, which the
# subscription saves: claude's total_cost_usd, kept on the reply's last
# message, for the question of what it saves later, not shown. claude
# gives the session's total, so a chat keeps its session's so far, and a
# reply's is the difference.
class AddApiCostToMessages < ActiveRecord::Migration[8.1]
  def change
    add_column :messages, :api_cost_usd, :float
    add_column :chats, :claude_session_cost_usd, :float
  end
end
