require "rails_helper"

RSpec.describe "The deploy status, in settings and the account menu", type: :component do
  let(:running) { "a6925952660758b42b016b5faa1b0b77dd49d0c7" }
  let(:latest) { "f00dfacec0ffee00000000000000000000000001" }
  let(:deployable) { true }

  before do
    DeployStatus.counts.clear
    allow(DeployStatus).to receive(:git).and_return("3")
    allow(GithubDeploy).to receive(:deployable?) { deployable }
  end

  def status(**options) = DeployStatus.new(deployed: running, **options)

  describe DeployStatusComponent do
    it "says overbee's on the latest version, linking what's running on GitHub" do
      page = render_inline(described_class.new(status: status))

      expect(page.at_css("#deploy-status h2").text).to eq("Overbee is on the latest version")
      expect(page.at_css("svg.text-success")).to be_present
      link = page.at_css("a[href='https://github.com/carlzulauf/overbee/commit/#{running}']")
      expect(link.text).to eq("a692595")
      expect(page.at_css("form")).to be_nil
    end

    it "says how far behind main it is, linking main's latest, with a button to deploy it" do
      page = render_inline(described_class.new(status: status(latest:)))

      expect(page.at_css("h2").text).to eq("Overbee is 3 commits behind main")
      expect(page.at_css("svg.text-warning")).to be_present
      expect(page.at_css("a[href$='#{latest}']").text).to eq("f00dfac")
      expect(page.at_css("form[action='/deploy'] button").text.squish).to eq("Deploy f00dfac")
    end

    it "says it's deploying once a deploy's started" do
      page = render_inline(described_class.new(status: status(latest:, deploying: {"sha" => latest, "at" => Time.current.iso8601})))

      expect(page.at_css("button[disabled]").text.squish).to eq("Deploying…")
      expect(page.at_css("form")).to be_nil
    end

    context "where overbee doesn't deploy itself" do
      let(:deployable) { false }

      it "has no button" do
        page = render_inline(described_class.new(status: status(latest:)))
        expect(page.at_css("form")).to be_nil
        expect(page.text).to include("doesn't deploy itself")
      end
    end
  end

  describe DeployMenuComponent do
    it "is empty while overbee's up to date" do
      page = render_inline(described_class.new(status: status))
      expect(page.at_css("#account-deploy-status.hidden").text.strip).to eq("")
    end

    it "says how many commits behind it is, with a small Deploy button, on one line" do
      page = render_inline(described_class.new(status: status(latest:)))

      line = page.at_css("#account-deploy-status > div.flex")
      expect(line.at_css("a").text).to eq("3 commits behind")
      expect(line.at_css("form[action='/deploy'] button.btn-xs").text).to eq("Deploy")
    end
  end

  describe AppHeaderComponent do
    it "has the menu's deploy status below Sign out, and follows the stream" do
      allow(DeployStatus).to receive(:running_revision).and_return(running)
      DeployStatus.main_moved!(latest)
      page = render_inline(AppHeaderComponent.new(user: User.new(name: "Carl Zulauf"), theme: nil))

      expect(page.at_css("turbo-cable-stream-source")).to be_present
      menu = page.at_css("#account-menu .flex-col")
      expect(menu.element_children.last["id"]).to eq("account-deploy-status")
      expect(menu.at_css("#account-deploy-status").text).to include("3 commits behind")
    end
  end
end
