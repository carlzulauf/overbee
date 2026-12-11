require "rails_helper"

# bin/deploy_latest in a checkout of a repo of its own, with a stand-in for
# bin/deploy_on_server that notes what it deployed
RSpec.describe "bin/deploy_latest" do
  let(:root) { Dir.mktmpdir("deploy-latest") }
  let(:origin) { File.join(root, "origin") }
  let(:checkout) { File.join(root, "checkout") }
  let(:deploys) { File.join(root, "deploys") }
  let(:script) { Rails.root.join("bin/deploy_latest").to_s }

  after { FileUtils.rm_rf(root) }

  def git(dir, *args)
    output, status = Open3.capture2e("git", "-C", dir, "-c", "user.name=Spec", "-c", "user.email=spec@example.com", *args)
    raise output unless status.success?
    output
  end

  def commit(message)
    git(origin, "commit", "--allow-empty", "--quiet", "-m", message)
    git(origin, "rev-parse", "HEAD").strip
  end

  def deploy(*args, on_server: "git rev-parse HEAD >> #{deploys}")
    stand_in = File.join(root, "deploy_on_server")
    File.write(stand_in, "#!/bin/sh\n#{on_server}\n")
    File.chmod(0o755, stand_in)
    Open3.capture2e({"DEPLOY_ON_SERVER" => stand_in}, script, *args, chdir: checkout)
  end

  def deployed = File.exist?(deploys) ? File.readlines(deploys, chomp: true) : []

  before do
    git(root, "init", "--quiet", "--initial-branch=main", origin)
    commit("First")
    git(root, "clone", "--quiet", origin, checkout)
  end

  it "pulls main and deploys it, then only deploys it again once it's moved, or it's forced" do
    second = commit("Second")
    output, status = deploy
    expect(status).to be_success, output
    expect(output).to include("Deploying #{second[0, 7]} Second")
    expect(deployed).to eq([second])

    output, status = deploy
    expect(status).to be_success
    expect(output).to include("#{second[0, 7]} Second is deployed already")
    expect(deployed).to eq([second])

    deploy("--force")
    third = commit("Third")
    deploy
    expect(deployed).to eq([second, second, third])
  end

  it "tries again once one's failed" do
    output, status = deploy(on_server: "exit 3")
    expect(status.exitstatus).to eq(3), output
    deploy
    expect(deployed).to eq([git(checkout, "rev-parse", "HEAD").strip])
  end

  it "waits for the one that's going to finish" do
    lock = File.join(checkout, "tmp/deploy.lock")
    FileUtils.mkdir_p(File.dirname(lock))
    File.open(lock, File::RDWR | File::CREAT) do |file|
      file.flock(File::LOCK_EX)
      waiting = Thread.new { deploy }
      sleep 0.5
      expect(waiting).to be_alive
      expect(deployed).to be_empty
      file.flock(File::LOCK_UN)
      output, status = waiting.value
      expect(status).to be_success, output
      expect(output).to include("Waiting for the deploy that's going to finish")
    end
    expect(deployed.size).to eq(1)
  end
end
