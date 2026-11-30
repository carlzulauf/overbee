# The Models page's card below the servers, picking the models chats use
# besides the one each picks: the default, which a new chat starts on, and
# the summarizer, which writes chats' titles (see ChatTitle). The default
# is one of the models enabled for chats; with none, a new chat starts on
# the last chat's. The summarizer can be any model still there; with none,
# titles are cut from my first message.
class ModelRolesComponent < ApplicationComponent
  def call
    tag.section(id: "model-roles", class: "rounded-box bg-base-100 p-2 shadow-sm", aria: {label: "Chat models"}) do
      safe_join([
        tag.h2("Chat models", class: "menu-title"),
        form_with(url: model_roles_path, method: :patch, class: "flex flex-col gap-1 px-2 pb-2", data: {controller: "auto-submit", action: "change->auto-submit#submit"}) do
          safe_join([
            field(:default_model_id, "Default for new chats", default_options, LlmModel.pickable.find_by(default_model: true)&.id,
              blank: "None: the last chat's model", hint: "A new chat starts on it, unless another's picked."),
            field(:summarizer_model_id, "Summarizer", LlmModel.summarizer_options, LlmModel.summarizer&.id,
              blank: "None: cut from the first message", hint: "Writes each chat's title, with an emoji, from the whole chat: after its first message, at /compact, and when asked. It needn't be enabled for chats.")
          ])
        end
      ])
    end
  end

  private

  def default_options
    LlmModel.picker_groups.map { |server, models| [server.name, models.map { [it.display_name, it.id] }] }
  end

  def field(name, label, options, selected, blank:, hint:)
    safe_join([
      label_tag(name, label, class: "label mt-2 text-xs"),
      select_tag(name, options_for_select([[blank, ""]]) + grouped_options_for_select(options, selected), class: "select select-sm w-full"),
      tag.p(hint, class: "label whitespace-normal text-xs")
    ])
  end
end
