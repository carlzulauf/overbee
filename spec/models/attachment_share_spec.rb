require "rails_helper"

RSpec.describe AttachmentShare do
  let(:project) { hosts(:local).projects.create!(key: "overbee", directory: "/src/overbee") }

  def upload(name)
    ProjectUploads.new(project).add_one(io: StringIO.new("x"), filename: name, content_type: "text/plain")
  end

  it "starts an upload's share with four random letters and digits, unsaved, and finds it once it's saved" do
    a = upload("a.txt")
    share = described_class.for(a)
    expect(share).to be_new_record
    expect(share.slug).to match(/\A[A-Za-z0-9]{4}\z/)
    expect(share).not_to be_public

    share.save!
    expect(described_class.for(a)).to eq(share)
  end

  it "skips a random slug that's taken" do
    tried = []
    allow(described_class).to receive(:exists?) { |slug:|
      tried << slug
      tried.size == 1
    }
    expect(described_class.random_slug).to eq(tried.last)
    expect(tried.size).to eq(2)
  end

  it "tells slugs apart by case" do
    described_class.create!(attachment: upload("a.txt"), slug: "AbCd")
    expect(described_class.new(attachment: upload("b.txt"), slug: "abcd")).to be_valid
    expect(described_class.new(attachment: upload("c.txt"), slug: "AbCd")).not_to be_valid
  end
end
