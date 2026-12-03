# Notes about the project, in Markdown, rendered as the chat's messages are
# (see Markdown): links, images, code and the project's files, as
# attachment:ID
class Widgets::Notes < Widgets::Base
  self.title = "Notes"
  self.description = "Notes in Markdown, with links and images"
  self.multiple = true

  setting :title, :string, label: "Title", placeholder: "Notes"
  setting :body, :text, label: "Notes", rows: 12,
    hint: "Markdown, with links, images, code, and attachment:ID for the project's files"

  validates :title, length: {maximum: 100}
  validates :body, length: {maximum: 100_000}
end
