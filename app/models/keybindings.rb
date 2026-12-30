# Overbee's keyboard shortcuts: each action's combo in a browser and in the
# desktop app (desktop/), the defaults with what I've rebound on the settings
# page laid over them, kept in users.keybindings as
# { "web" => { action => combo }, "desktop" => { ... } }. An empty combo is
# one I've unbound.
#
# A combo is its modifiers, in the order Ctrl, Alt, Shift, Meta, then its
# key, joined by +: "Ctrl+Shift+T", "Alt+1", "F11", "/". Letters are upper
# case. A key that's a character of its own leaves Shift out, as it's in the
# character already: Ctrl+Shift+/ is "Ctrl+?". shortcuts.js and the desktop
# app make the same names from a key press.
class Keybindings
  PLATFORMS = %w[web desktop]
  MODIFIERS = %w[Ctrl Alt Shift Meta]
  NAMED_KEYS = %w[Tab Enter Escape Space Backspace Delete Insert Home End PageUp PageDown
    ArrowUp ArrowDown ArrowLeft ArrowRight] + (1..12).map { "F#{it}" }

  # id, label, web default, desktop default. A nil web default is an action
  # only the desktop app has, as tabs are the browser's own there.
  Action = Data.define(:id, :label, :web, :desktop) do
    def desktop_only? = web.nil?
  end

  ACTIONS = [
    Action.new("cheat_sheet", "Show shortcuts", "Ctrl+?", "Ctrl+?"),
    Action.new("focus_search", "Search chats (rbbot)", "/", "/"),
    Action.new("dashboard", "Go to projects", "Alt+Shift+H", "Alt+Shift+H"),
    Action.new("settings", "Open settings", "Alt+Shift+S", "Alt+Shift+S"),
    Action.new("fullscreen", "Toggle full screen", "Alt+Shift+F", "F11"),
    Action.new("next_tool", "Next tool in project", "Alt+Shift+ArrowRight", "Ctrl+Shift+PageDown"),
    Action.new("prev_tool", "Previous tool in project", "Alt+Shift+ArrowLeft", "Ctrl+Shift+PageUp"),
    Action.new("new_tab", "New tab", nil, "Ctrl+T"),
    Action.new("new_window", "New window", nil, "Ctrl+Shift+N"),
    Action.new("close_tab", "Close tab", nil, "Ctrl+W"),
    Action.new("next_tab", "Next tab", nil, "Ctrl+Tab"),
    Action.new("prev_tab", "Previous tab", nil, "Ctrl+Shift+Tab"),
    Action.new("next_project", "Next project", nil, "Ctrl+PageDown"),
    Action.new("prev_project", "Previous project", nil, "Ctrl+PageUp"),
    *(1..9).map { Action.new("project_#{it}", "Project #{it}", nil, "Alt+#{it}") },
    Action.new("reload", "Reload tab", nil, "F5"),
    Action.new("reload_alt", "Reload tab (alternate)", nil, "Ctrl+R"),
    Action.new("back", "Back", nil, "Alt+ArrowLeft"),
    Action.new("forward", "Forward", nil, "Alt+ArrowRight"),
    Action.new("zoom_in", "Zoom in", nil, "Ctrl+="),
    Action.new("zoom_out", "Zoom out", nil, "Ctrl+-"),
    Action.new("zoom_reset", "Actual size", nil, "Ctrl+0"),
    Action.new("quit", "Quit", nil, "Ctrl+Q")
  ].index_by(&:id)

  # What browsers keep for themselves, which a page never sees, so they can't
  # be bound in one
  RESERVED_WEB = Set[
    *%w[Ctrl Meta].flat_map { |mod| %w[W T N Q L Tab PageUp PageDown].map { "#{mod}+#{it}" } },
    *%w[Ctrl Meta].flat_map { |mod| %w[W T N Q Tab PageUp PageDown].map { "#{mod}+Shift+#{it}" } },
    *%w[Ctrl Meta].flat_map { |mod| (1..9).map { "#{mod}+#{it}" } },
    "F11", "Alt+F4", "Alt+Home", "Ctrl+Shift+Delete"
  ]

  class Invalid < StandardError; end

  def self.reserved?(platform, combo)
    platform == "web" && RESERVED_WEB.include?(combo)
  end

  # A combo in its one spelling, or nil when it isn't one
  def self.normalize(combo)
    *mods, key = combo.to_s.strip.split(/\+(?=.)/)
    mods = mods.map(&:capitalize)
    return if key.blank? || mods.uniq.size != mods.size || !(mods - MODIFIERS).empty?
    key = key.upcase if key.match?(/\A[a-z]\z/i)
    key = "Space" if key == " "
    return unless key.in?(NAMED_KEYS) || key.match?(/\A[[:graph:]]\z/)
    mods -= ["Shift"] unless key.in?(NAMED_KEYS) || key.match?(/\A[A-Z]\z/)
    [*MODIFIERS & mods, key].join("+")
  end

  def initialize(overrides)
    @overrides = PLATFORMS.to_h { [it, (overrides || {})[it].to_h.slice(*ACTIONS.keys)] }
  end

  attr_reader :overrides

  # action id => combo, or nil when unbound, for every action the platform has
  def for(platform)
    actions(platform).to_h do |action|
      combo = @overrides[platform].fetch(action.id) { action.public_send(platform) }
      [action.id, combo.presence]
    end
  end

  def actions(platform)
    ACTIONS.values.reject { platform == "web" && it.desktop_only? }
  end

  # Binds an action to a combo, an empty one to unbind it, or nil to go back
  # to its default. Raises Invalid with the reason it can't.
  def set(platform, id, combo)
    raise Invalid, "Unknown platform" unless platform.in?(PLATFORMS)
    action = ACTIONS[id] or raise Invalid, "Unknown action"
    raise Invalid, "#{action.label} is only in the desktop app" if platform == "web" && action.desktop_only?
    if combo.nil?
      @overrides[platform].delete(id)
      return self
    end
    unless combo == ""
      combo = self.class.normalize(combo) or raise Invalid, "That isn't a key combination"
      raise Invalid, "Browsers keep #{combo} for themselves" if self.class.reserved?(platform, combo)
      taken = self.for(platform).find { |other, bound| other != id && bound == combo }
      raise Invalid, "#{combo} is already #{ACTIONS[taken.first].label}" if taken
    end
    @overrides[platform][id] = combo
    self
  end

  # What a page gives shortcuts.js, and the desktop app through it
  def payload(platform)
    {
      platform:,
      bindings: self.for(platform),
      labels: actions(platform).to_h { [it.id, it.label] },
      reserved: (platform == "web") ? RESERVED_WEB.to_a : []
    }
  end
end
