require "rails_helper"

RSpec.describe RunningJobs do
  # A reloader of its own, which always has a change to reload, as the
  # app's does in development once a file's changed
  let(:reloader) do
    Class.new(ActiveSupport::Reloader) do
      self.check = -> { true }
      singleton_class.prepend(RunningJobs::DeferReload)
    end
  end

  it "counts the jobs running, however their blocks end" do
    expect(RunningJobs.any?).to be(false)
    RunningJobs.during do
      RunningJobs.during { expect(RunningJobs.any?).to be(true) }
      expect(RunningJobs.any?).to be(true)
    end
    expect { RunningJobs.during { raise "boom" } }.to raise_error("boom")
    expect(RunningJobs.any?).to be(false)
  end

  it "puts off a reload while a job runs, and reloads once none is" do
    RunningJobs.during { expect(reloader.check!).to be(false) }
    expect(reloader.check!).to be(true)
  end

  it "keeps a change it's put off" do
    checks = 0
    reloader.check = -> { (checks += 1) == 1 }
    expect(reloader.check!).to be(true)
    RunningJobs.during { expect(reloader.check!).to be(false) }
    expect(reloader.check!).to be(true)
  end
end
