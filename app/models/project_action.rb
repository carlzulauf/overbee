# What clicking a project on the dashboard opens, as this device chose in the
# account menu: its landing page, its rbbot page, its terminal or its editor.
# The ⋮ menu still has all of them.
module ProjectAction
  CHOICES = [["Project", "home"], ["rbbot", "rbbot"], ["Terminal", "terminal"], ["Editor", "editor"]]
  DEFAULT = "home"

  def self.pick(value)
    value.presence_in(CHOICES.map(&:last)) || DEFAULT
  end

  # The editor is only a choice where there is one
  def self.choices
    Editor.available? ? CHOICES : CHOICES.reject { |_, value| value == "editor" }
  end

  # Where a project's link goes. A terminal that can't be opened, or an editor
  # overbee doesn't have, falls back to the project's page.
  def self.path(host, project, action)
    routes = Rails.application.routes.url_helpers
    case action
    when "rbbot" then return routes.new_host_project_chat_path(host, project)
    when "terminal" then return routes.new_host_project_terminal_path(host, project) if project.terminal?
    when "editor" then return routes.host_project_editor_path(host, project) if Editor.available?
    end
    routes.host_project_path(host, project)
  end
end
