# The chat's ⋮ menu, in the project page's header. At its top, the chat's
# model, its effort and its connectors (chats/_settings). A chat's goes on
# with a new chat, its Ruby REPL, Compact and its Auto switch
# (ChatCompactItemComponent), its title and slug (ChatNamesComponent),
# Export, Send to another machine's overbee, and Archive. A new chat's,
# given just the project, has what it starts with, and Save draft. Its
# buttons submit forms kept outside it, as daisyUI styles a menu's items
# only as its li's direct children.
class ChatMenuComponent < ApplicationComponent
  def initialize(chat: nil, project: chat.project)
    @chat = chat
    @project = project
    @host = @project.host
  end

  def new_chat? = @chat.nil?

  def settings? = new_chat? || !@chat.archived?

  def chat_path(action) = polymorphic_path([@host, @project, @chat], action:)

  def new_chat_path = new_host_project_chat_path(@host, @project)

  def ruby_process_path = host_project_ruby_process_path(@host, @project, Rbbot::Resident.name_for(chat: @chat))

  def sends_path = host_project_chat_sends_path(@host, @project, @chat)

  def compactions_path = host_project_chat_compactions_path(@host, @project, @chat)

  def archive_label = @chat.archived? ? "Unarchive" : "Archive"

  def archive_path = chat_path(@chat.archived? ? :unarchive : :archive)
end
