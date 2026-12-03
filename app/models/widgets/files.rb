# The files uploaded to the project, and where to drop more (see
# UploadsController)
class Widgets::Files < Widgets::Base
  self.title = "Files"
  self.description = "Files kept with the project, which its chats can see"
  self.default = true
  width 2
end
