# The web search providers the web_search tool uses (see WebSearch), set up
# in Settings: SearXNG at its URL, and Brave with its API key
class CreateSearchProviders < ActiveRecord::Migration[8.1]
  def change
    create_table :search_providers do |t|
      t.string :kind, null: false
      t.string :base_url
      t.text :api_key
      t.timestamps
    end
    add_index :search_providers, :kind, unique: true
  end
end
