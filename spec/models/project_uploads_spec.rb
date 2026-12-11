require "rails_helper"

RSpec.describe ProjectUploads do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:uploads) { described_class.new(project) }
  let(:stream) { "#{project.to_gid_param}:uploads" }
  let(:target) { %(target="uploads_project_#{project.id}") }

  def file(name) = {io: StringIO.new("data"), filename: name}

  it "adds files to the project's uploads, in order, as they're given" do
    added = uploads.add([file("a.mp4"), {io: StringIO.new("png"), filename: "b.png", content_type: "image/png", identify: false, metadata: {"source" => "rbbot"}}])
    expect(added.map { it.filename.to_s }).to eq(%w[a.mp4 b.png])
    expect(project.uploads.map(&:id)).to match_array(added.map(&:id))
    expect(added.last.content_type).to eq("image/png")
    expect(added.last.blob.metadata).to include("source" => "rbbot")
    expect(uploads.add_one(**file("c.txt")).filename.to_s).to eq("c.txt")
  end

  it "replaces the Files widget's list as it adds and deletes them" do
    project.widgets.create!(kind: "files").update_settings("width" => "2")
    expect { uploads.add_one(**file("clip.mp4")) }
      .to have_broadcasted_to(stream).with(a_string_including(%(action="replace"), target, "clip.mp4", 'aria-label="Download"'))

    upload = project.uploads.sole
    expect { uploads.delete(upload) }
      .to have_broadcasted_to(stream).with(a_string_including(target, "Nothing's been uploaded yet."))
    expect(project.uploads.reload).to be_empty
    expect(ActiveStorage::Blob.exists?(upload.blob_id)).to be(false)
  end

  it "lists them compact in a widget a column wide" do
    project.widgets.create!(kind: "files").update_settings("width" => "1")
    expect { uploads.add_one(**file("notes.txt")) }
      .to have_broadcasted_to(stream).with(a_string_including("notes.txt").and(excluding('aria-label="Download"')))
  end

  it "says nothing to a project without a Files widget" do
    expect { uploads.add_one(**file("clip.mp4")) }.not_to have_broadcasted_to(stream)
  end

  # Not quite a_string_including's opposite, for use with and
  def excluding(text) = satisfy("not including #{text}") { !it.include?(text) }
end
