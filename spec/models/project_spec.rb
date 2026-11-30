require "rails_helper"

RSpec.describe Project do
  let(:host) { hosts(:local) }

  it "is keyed uniquely per host" do
    host.projects.create!(key: "app", directory: "/src/app")

    expect(host.projects.build(key: "app", directory: "/src/other")).not_to be_valid
    expect(hosts(:remote).projects.build(key: "app", directory: "/src/app")).to be_valid
  end

  describe "#touch_access!" do
    it "saves a new project, with when it was accessed" do
      project = Project.new(host:, key: "notes", directory: "/home/carl/notes")
      project.touch_access!
      expect(host.projects.find_by(key: "notes")).to have_attributes(directory: "/home/carl/notes", accessed_at: be_within(1.second).of(Time.current))
    end

    it "updates a saved one" do
      project = host.projects.create!(key: "app", directory: "/old", accessed_at: 1.week.ago)
      project.directory = "/new"
      project.touch_access!

      expect(project.reload).to have_attributes(directory: "/new", accessed_at: be_within(1.second).of(Time.current))
    end
  end

  it "is active with a session, and launchable as its tproj project is" do
    project = Project.new(host:, key: "app", directory: "/src/app")
    expect(project).to have_attributes(active?: false, launchable?: false, session_name: "app")

    project.tproj = TprojProject.new("key" => "app", "session" => "ap", "exists" => true)
    expect(project).to have_attributes(launchable?: true, session_name: "ap")

    project.session = Tmux::SessionInfo.new("app-2", 1, 0, Time.current, Time.current, "/src/app")
    expect(project).to have_attributes(active?: true, session_name: "app-2")
  end

  it "is short named by its tproj abbreviation, when it has one" do
    project = Project.new(host:, key: "overbee", directory: "/src/overbee")
    expect(project.short_name).to eq("overbee")

    project.tproj = TprojProject.new("key" => "overbee", "abbr" => "ovb")
    expect(project.short_name).to eq("ovb")

    project.tproj = TprojProject.new("key" => "overbee", "abbr" => "")
    expect(project.short_name).to eq("overbee")
  end

  it "goes with its host" do
    host.projects.create!(key: "app", directory: "/src/app")
    expect { host.destroy }.to change(Project, :count).by(-1)
  end
end
