require "rails_helper"

# Each emulator stays removable: nothing outside its directory may name it.
RSpec.describe "emulator isolation" do
  ids = Emulator::ROOT.children.select(&:directory?).map { |path| path.basename.to_s }
  shared_code = Rails.root.glob("{app,config,lib}/**/*").select(&:file?)
    .reject { |path| path.to_s.include?("/assets/builds/") || path.extname == ".enc" }

  it "finds the emulators" do
    expect(Emulator.all.map(&:id)).to match_array(ids)
    expect(ids).not_to be_empty
  end

  ids.each do |id|
    describe id do
      %w[emulator.yml importmap.rb adapter.js adapter.css].each do |file|
        it("has #{file}") { expect(Emulator::ROOT.join(id, file)).to exist }
      end

      it "exports mount" do
        expect(Emulator::ROOT.join(id, "adapter.js").read).to match(/export async function mount\(/)
      end

      it "is pinned for the browser" do
        expect(Rails.application.importmap.packages).to have_key("emulators/#{id}/adapter")
      end

      it "is named only in its own directory" do
        # TERM=xterm-256color is the terminal type, not the emulator
        pattern = /\b#{Regexp.escape(id)}\b(?!-256color)|#{Regexp.escape(id.tr("_", "-"))}(?!-256color)/i
        offenders = shared_code.select { |path| path.read.scrub.match?(pattern) }
          .reject { |path| path.basename.to_s == "overbee.yml" } # the configured default, optional
        expect(offenders).to be_empty
      end
    end
  end

  it "falls back when a chosen emulator is gone" do
    expect(Emulator.pick("removed-long-ago").id).to eq(OVERBEE[:default_emulator])
  end
end
