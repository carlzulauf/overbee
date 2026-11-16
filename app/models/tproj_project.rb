# A project configured for tproj on some host, as `tproj --list --json` gives it
class TprojProject
  attr_reader :key, :abbr, :dir, :session, :windows

  def initialize(attributes)
    @key, @abbr, @dir, @session, @windows, @exists, @distrobox =
      attributes.values_at("key", "abbr", "dir", "session", "windows", "exists", "distrobox")
  end

  # Abbreviations are random when unconfigured, so the key stands in
  def launch_name
    abbr.presence || key
  end

  def exists?
    @exists
  end

  # Their tmux servers use separate sockets, which overbee doesn't look at
  def distrobox?
    @distrobox.present?
  end

  def launchable?
    exists? && !distrobox?
  end
end
