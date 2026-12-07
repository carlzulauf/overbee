require "rails_helper"

RSpec.describe Attachments do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }

  def attach(filename, content_type, data = "data")
    project.uploads.attach(io: StringIO.new(data), filename:, content_type:, identify: false)
    project.uploads.includes(:blob).order(:id).last
  end

  def png(width, height) = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b + [width, height].pack("NN") + "\x08\x02\x00\x00\x00 pixels".b

  describe ".reference" do
    it "is attachment:ID, which .id reads back" do
      upload = attach("notes.txt", "text/plain")
      expect(described_class.reference(upload)).to eq("attachment:#{upload.id}")
      expect(described_class.id(described_class.reference(upload))).to eq(upload.id)
    end
  end

  describe "#attached" do
    it "is the project's files my message says I attached, once each, in its order, without those that are gone" do
      a = attach("a.txt", "text/plain")
      b = attach("b.png", "image/png")
      content = "Look\n#{described_class.attached_line(b)}\n#{described_class.attached_line(a)}\n" \
        "#{described_class.attached_line(b)}\n[Attached: gone.txt (text/plain, 1 Byte), attachment:#{b.id + 100}]"
      expect(described_class.new(project).attached(content)).to eq([b, a])
      expect(described_class.new(project).attached(nil)).to eq([])
    end

    it "leaves out another project's files" do
      theirs = hosts(:local).projects.create!(key: "other", directory: "/x")
      theirs.uploads.attach(io: StringIO.new("x"), filename: "x.txt", content_type: "text/plain", identify: false)
      expect(described_class.new(project).attached(described_class.attached_line(theirs.uploads.sole))).to eq([])
    end
  end

  describe ".image" do
    it "is an image the model can look at" do
      image = described_class.image(attach("shot.png", "image/png", png(1100, 700)))
      expect(image).to be_a(Rbbot::Image).and have_attributes(path: "shot.png", media_type: "image/png", width: 1100, height: 700)
      expect(image.data.unpack1("m0")).to eq(png(1100, 700))
    end

    it "is nil for a file that isn't an image, and why not for one too big" do
      expect(described_class.image(attach("notes.txt", "text/plain"))).to be_nil
      expect(described_class.image(attach("huge.png", "image/png", png(9000, 10))))
        .to eq("huge.png (image/png, 36 Bytes) is 9000×10, and an image you're shown can be #{Rbbot::Tools::ReadFile::IMAGE_SIDE} pixels a side at most.")
    end
  end
end
