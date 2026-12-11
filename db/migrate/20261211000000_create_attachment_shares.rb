# A project's upload shared publicly, at /s/:slug (see AttachmentShare). Its
# share stays when it's made private again, so sharing it again gives the
# same link, and goes with the upload.
class CreateAttachmentShares < ActiveRecord::Migration[8.1]
  def change
    create_table :attachment_shares do |t|
      t.references :attachment, null: false, index: {unique: true},
        foreign_key: {to_table: :active_storage_attachments, on_delete: :cascade}
      t.string :slug, null: false, index: {unique: true}
      t.boolean :public, null: false, default: false
      t.timestamps
    end
  end
end
