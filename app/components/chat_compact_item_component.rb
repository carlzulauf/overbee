# The Compact item in the chat's ⋮ menu: Compact, which compacts the chat
# now (see Chat#compact!), and, right-aligned beside it, Auto, the chat's
# switch for compacting by itself (see Chat#compaction_due?), saved as
# it's toggled. It's off, and says why, when the model has no threshold.
# The composer's Auto is auto-run, so the title says which this is.
# Replaced whole as it's switched, in any tab (Chat#broadcast_compact_item).
class ChatCompactItemComponent < ApplicationComponent
  def self.target(chat) = dom_id(chat, :compact_item)

  def initialize(chat:)
    @chat = chat
  end

  def chat_path = polymorphic_path([@chat.project.host, @chat.project, @chat])

  def model = @chat.usable_model

  def threshold = model&.auto_compact_threshold

  def auto_title
    if model.nil? then "Pick a model for this chat to compact it by itself"
    elsif !model.auto_compact? then "#{model.display_name} has auto-compaction off on the Models page"
    elsif threshold.nil? then "#{model.display_name}'s context length isn't known"
    else "Compact this chat by itself before the model's sent more than #{LlmModel.short_tokens(threshold)} tokens"
    end
  end
end
