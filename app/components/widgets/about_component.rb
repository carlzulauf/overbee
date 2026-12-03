# The project's directory, host, tmux session, tproj project and git
# checkout. Wider, its details are in two columns of their own.
class Widgets::AboutComponent < Widgets::BaseComponent
  def git = project.git

  def details_class
    columns = wide? ? "lg:grid-cols-[auto_minmax(0,1fr)_auto_minmax(0,1fr)]" : ""
    "grid grid-cols-[auto_minmax(0,1fr)] gap-x-4 gap-y-2 text-sm #{columns}"
  end
end
