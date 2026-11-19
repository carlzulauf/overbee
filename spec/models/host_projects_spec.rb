require "rails_helper"

RSpec.describe HostProjects do
  let(:host) { hosts(:local) }
  let(:today) { Date.new(2026, 11, 15) }

  def session(name, path: "/src/#{name}", activity: 1.minute.ago)
    Tmux::SessionInfo.new(name, 1, 0, activity, 1.day.ago, path)
  end

  def tproj(key, session: key, dir: "/src/#{key}", exists: true, distrobox: nil)
    TprojProject.new("key" => key, "session" => session, "dir" => dir, "exists" => exists, "distrobox" => distrobox)
  end

  def record(key, directory: "/src/#{key}", accessed_at: nil)
    host.projects.create!(key: key, directory: directory, accessed_at: accessed_at)
  end

  def projects(sessions: [], tproj: [], records: host.projects.to_a)
    described_class.new(host, sessions:, tproj:, records:)
  end

  describe "resolving" do
    it "gives a tproj project the session tproj names for it" do
      work = session("ob", path: "/elsewhere")
      found = projects(sessions: [work], tproj: [tproj("overbee", session: "ob")])

      expect(found.all.map(&:key)).to eq(%w(overbee))
      expect(found.find("overbee")).to have_attributes(session: work, directory: "/src/overbee", active?: true)
    end

    it "or else a session started in its directory, a trailing slash or not" do
      work = session("scratch", path: "/src/overbee/")
      found = projects(sessions: [work], tproj: [tproj("overbee", session: "ob")])

      expect(found.all.map(&:key)).to eq(%w(overbee))
      expect(found.find("overbee").session).to eq(work)
    end

    it "prefers the named session over one in the directory" do
      named, other = session("ob", path: "/tmp"), session("scratch", path: "/src/overbee")
      found = projects(sessions: [other, named], tproj: [tproj("overbee", session: "ob")])

      expect(found.find("overbee").session).to eq(named)
      expect(found.find("scratch")).to have_attributes(session: other, directory: "/src/overbee")
    end

    it "makes a project of a session that matches no tproj project, named after it, in its directory" do
      found = projects(sessions: [session("notes", path: "/home/carl/notes")])

      expect(found.find("notes")).to have_attributes(directory: "/home/carl/notes", active?: true, tproj: nil, new_record?: true)
    end

    it "gives each of two sessions in one directory a project of its own" do
      first, second = session("a", path: "/src/x", activity: 1.minute.ago), session("b", path: "/src/x", activity: 1.hour.ago)
      found = projects(sessions: [first, second], tproj: [tproj("x", session: "xx")])

      expect(found.find("x").session).to eq(first)
      expect(found.find("b").session).to eq(second)
      expect(found.all.size).to eq(2)
    end

    it "keys a session apart when it's named like another tproj project" do
      found = projects(sessions: [session("overbee", path: "/tmp")], tproj: [tproj("overbee", session: "ob")])

      expect(found.find("overbee")).not_to be_active
      expect(found.find("overbee-session")).to have_attributes(active?: true, directory: "/tmp")
    end

    it "leaves a tproj project with no session inactive" do
      expect(projects(tproj: [tproj("app")]).find("app")).not_to be_active
    end

    it "uses a project's record, keeping its directory current" do
      saved = record("notes", directory: "/old", accessed_at: 1.day.ago)
      found = projects(sessions: [session("notes", path: "/new")])

      expect(found.find("notes")).to equal(saved).and have_attributes(directory: "/new", active?: true)
    end

    it "keeps a record that's neither a tproj project nor a session as an inactive project" do
      record("gone")
      expect(projects.find("gone")).to have_attributes(persisted?: true, active?: false)
    end

    it "doesn't use another host's records" do
      hosts(:remote).projects.create!(key: "elsewhere", directory: "/x")
      allow(host.tmux).to receive(:sessions).and_return([])
      allow(host).to receive(:tproj_projects).and_return([])

      expect(described_class.for(host).all).to be_empty
    end

    it "has only the records of a host that can't be reached, without asking tproj" do
      record("app")
      allow(host.tmux).to receive(:sessions).and_return(nil)
      expect(host).not_to receive(:tproj_projects)

      expect(described_class.for(host).all.map(&:key)).to eq(%w(app))
    end
  end

  describe "#for_session" do
    it "finds the project with the session, whatever its key" do
      found = projects(sessions: [session("ob"), session("notes")], tproj: [tproj("overbee", session: "ob")])

      expect(found.for_session("ob").key).to eq("overbee")
      expect(found.for_session("notes").key).to eq("notes")
      expect(found.for_session("gone")).to be_nil
    end

    it "or the tproj project that would launch it" do
      found = projects(tproj: [tproj("app", session: "app-main")])
      expect(found.for_session("app-main").key).to eq("app")
    end
  end

  describe "#listed" do
    let(:many) { %w(a b c d e f g h).map { |key| tproj(key) } }

    it "lists every active project, however many, most recently active first" do
      sessions = %w(s1 s2 s3 s4 s5 s6).each_with_index.map { |name, i| session(name, activity: i.minutes.ago) }
      listed = projects(sessions: sessions.reverse, tproj: many).listed(date: today)

      expect(listed.map(&:key)).to eq(%w(s1 s2 s3 s4 s5 s6))
    end

    it "fills up to 5 with the most recently accessed inactive projects, then random launchable tproj ones" do
      record("old", accessed_at: 2.days.ago)
      record("new", accessed_at: 1.hour.ago)
      record("never")
      listed = projects(sessions: [session("live")], tproj: many).listed(date: today)

      expect(listed.map(&:key).first(3)).to eq(%w(live new old))
      expect(listed.size).to eq(5)
      expect(listed.last(2).map(&:key)).to all(be_in(%w(a b c d e f g h)))
    end

    it "doesn't list a random project twice when it was also accessed" do
      record("a", accessed_at: 1.hour.ago)
      listed = projects(tproj: many).listed(date: today)

      expect(listed.map(&:key).first).to eq("a")
      expect(listed.map(&:key).uniq.size).to eq(5)
    end

    it "picks only launchable tproj projects at random" do
      tproj = [tproj("box", distrobox: "fedora"), tproj("missing", exists: false), tproj("ok")]
      expect(projects(tproj:).listed(date: today).map(&:key)).to eq(%w(ok))
    end

    it "shuffles the same way all day, per machine, and differently the next" do
      days = (0..6).map { |offset| projects(tproj: many).listed(date: today + offset).map(&:key) }

      expect(projects(tproj: many).listed(date: today).map(&:key)).to eq(days.first)
      expect(days.uniq.size).to be > 1
    end
  end

  describe "#unlisted" do
    it "holds every inactive project not listed, launchable first, by key" do
      tproj = %w(f e d c b a).map { |key| tproj(key) } + [tproj("box", distrobox: "fedora")]
      found = projects(sessions: [session("live")], tproj:)
      listed = found.listed(date: today)
      unlisted = found.unlisted(date: today)

      expect(listed.size + unlisted.size).to eq(8)
      expect(unlisted).not_to include(*listed)
      expect(unlisted.last.key).to eq("box")
      expect(unlisted.map(&:key)[0..-2]).to eq(unlisted.map(&:key)[0..-2].sort)
    end
  end

  describe "#for_directory" do
    it "is the project of a directory or the nearest one above it, or a new one named after it" do
      host = hosts(:local)
      app = host.projects.create!(key: "app", directory: "/src/app")
      host.projects.create!(key: "engine", directory: "/src/app/engine")
      projects = HostProjects.new(host, sessions: [], tproj: [], records: host.projects.to_a)
      expect(projects.for_directory("/src/app/lib")).to eq(app)
      expect(projects.for_directory("/src/app/engine/lib").key).to eq("engine")
      expect(projects.for_directory("/src/application")).to have_attributes(key: "application", directory: "/src/application", persisted?: false)
      expect(projects.for_directory("/srv/app")).to have_attributes(key: "app-session", persisted?: false)
    end
  end
end

