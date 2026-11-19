# A host's projects, put together from its tproj projects, its tmux sessions
# and the records of projects overbee has touched there:
#
# - Each tproj project is one, with the session tproj names for it, or else a
#   session started in its directory.
# - Each session left over is a project of its own, named after the session,
#   with its directory. Sessions and projects are 1:1, so two sessions in one
#   directory are two projects.
# - A record that's neither, like a session's project once the session's
#   gone, is still an inactive project.
#
# Projects are Project records where there are any, and new ones otherwise,
# with their session and tproj project set.
class HostProjects
  # How many the dashboard lists before the rest are folded away
  LISTED = 5

  attr_reader :host, :all

  # The live projects, asking the host. One that can't be reached has only its
  # records, all inactive.
  def self.for(host)
    sessions = host.tmux.sessions
    new(host, sessions: sessions || [], tproj: sessions ? host.tproj_projects : [], records: host.projects.to_a)
  end

  def initialize(host, sessions:, tproj:, records:)
    @host = host
    @records = records.index_by(&:key)
    @all = []

    claimed = claim_sessions(sessions, tproj)
    tproj.each { |project| add(project.key, project.dir, session: claimed[project], tproj: project) }
    (sessions - claimed.values).each { |session| add(unused_key(session.name), session.path, session: session) }
    @records.each_value { |record| @all << record unless find(record.key) }
  end

  def find(key)
    @all.detect { |project| project.key == key }
  end

  # The project a directory is in, as the rbbot CLI starts a session there:
  # the one whose directory it is, or the nearest above it. With none, a new
  # one for the directory, named after it, as a session's would be, which
  # isn't saved until it's accessed.
  def for_directory(directory)
    directory = directory.to_s.chomp("/").presence || "/"
    found = @all.select { |project| inside?(directory, project.directory) }.max_by { it.directory.to_s.chomp("/").size }
    found || Project.new(host: @host, key: unused_key(File.basename(directory).presence || "root"), directory: directory)
  end

  # The project a tmux session's terminal is for: the one with that session,
  # or else the tproj project that's launching it
  def for_session(name)
    @all.detect { |project| project.session&.name == name } ||
      @all.detect { |project| !project.active? && project.tproj&.session == name }
  end

  # Most recently active first, as tmux's sessions are
  def active
    @all.select(&:active?).sort_by { |project| -project.session.activity.to_i }
  end

  def inactive
    @all.reject(&:active?)
  end

  # What the dashboard lists: every active project, then the most recently
  # accessed inactive ones, then launchable tproj projects at random, until
  # there are LISTED. The random ones stay put through the day, as the card
  # refreshes often.
  def listed(date: Date.current)
    listed = active
    listed += recently_accessed.first([LISTED - listed.size, 0].max)
    listed + random_launchable(date).excluding(listed).first([LISTED - listed.size, 0].max)
  end

  # Every inactive project the dashboard doesn't list, launchable ones first
  def unlisted(date: Date.current)
    (inactive - listed(date:)).sort_by { |project| [project.launchable? ? 0 : 1, project.key] }
  end

  private

  # Each tproj project's session: the one tproj names, or else one in its
  # directory, most recently active first. A session goes to one project.
  def claim_sessions(sessions, tproj)
    claimed = {}
    tproj.each do |project|
      session = sessions.detect { |session| session.name == project.session }
      claimed[project] = session if session && !claimed.value?(session)
    end
    tproj.each do |project|
      next if claimed[project]
      session = sessions.detect { |session| !claimed.value?(session) && same_directory?(session.path, project.dir) }
      claimed[project] = session if session
    end
    claimed
  end

  def inside?(directory, project_directory)
    project_directory = project_directory.to_s.chomp("/")
    project_directory.present? && (directory == project_directory || directory.start_with?("#{project_directory}/"))
  end

  def same_directory?(a, b)
    a.present? && b.present? && a.chomp("/") == b.chomp("/")
  end

  def add(key, directory, session: nil, tproj: nil)
    project = @records[key] || Project.new(host: @host, key: key)
    project.directory = directory if directory.present?
    project.session, project.tproj = session, tproj
    @all << project
  end

  # A session named like a tproj project that isn't its own gets a key of its own
  def unused_key(name)
    key = name
    key = "#{key}-session" while find(key)
    key
  end

  def recently_accessed
    inactive.select(&:accessed_at).sort_by { |project| -project.accessed_at.to_f }
  end

  def random_launchable(date)
    seed = Digest::SHA256.hexdigest("#{@host.name} #{date.iso8601}").first(16).to_i(16)
    inactive.select(&:launchable?).sort_by(&:key).shuffle(random: Random.new(seed))
  end
end
