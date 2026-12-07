# Videos downloaded from a link by a project's Download video widget (see
# VideoDownload): the link, how it's going, the attachments it made, and
# the chat rbbot was asked in if it failed.
class CreateVideoDownloads < ActiveRecord::Migration[8.1]
  def change
    create_table :video_downloads do |t|
      t.references :project, null: false, foreign_key: {on_delete: :cascade}, index: false
      t.string :url, null: false
      t.string :status, null: false, default: "queued"
      t.string :progress
      t.text :error
      t.json :upload_ids, null: false, default: []
      t.references :chat, foreign_key: {on_delete: :nullify}
      t.timestamps
      t.index [:project_id, :created_at]
    end
  end
end
