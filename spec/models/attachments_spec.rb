require "rails_helper"

RSpec.describe Attachments do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }

  def attach(filename, content_type)
    project.uploads.attach(io: StringIO.new("data"), filename:, content_type:, identify: false)
    project.uploads.includes(:blob).order(:id).last
  end

  describe ".reference" do
    it "is attachment:ID, which .id reads back" do
      upload = attach("notes.txt", "text/plain")
      expect(described_class.reference(upload)).to eq("attachment:#{upload.id}")
      expect(described_class.id(described_class.reference(upload))).to eq(upload.id)
    end
  end
end
