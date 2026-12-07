require "rails_helper"

RSpec.describe VideoDownloader do
  # A yt-dlp of its own, on the PATH, which does what the test says: writes
  # a file where it's told to, says how it's going, or fails
  around do |example|
    Dir.mktmpdir("fake-yt-dlp-") do |bin|
      @bin = bin
      path = ENV["PATH"]
      ENV["PATH"] = "#{bin}#{File::PATH_SEPARATOR}#{path}"
      described_class.reset!
      example.run
    ensure
      ENV["PATH"] = path
      described_class.reset!
    end
  end

  def fake_yt_dlp(script)
    File.write(File.join(@bin, "yt-dlp"), "#!/bin/sh\n#{script}\n")
    File.chmod(0o755, File.join(@bin, "yt-dlp"))
  end

  it "runs yt-dlp for the link, as an MP4 up to 1080p, given each line and its progress" do
    fake_yt_dlp(<<~SH)
      while [ "$1" != "--paths" ]; do shift; done
      echo "[download]  42.5% of 3.00MiB"
      echo "[download] 100% of 3.00MiB"
      echo video > "$2/Clip [123].mp4"
      touch "$2/Clip [123].mp4.part"
    SH
    lines = []
    Dir.mktmpdir do |dir|
      files = described_class.new("https://x.com/a/status/1").download(dir) { |line, percent| lines << [line, percent] }
      expect(files).to eq([File.join(dir, "Clip [123].mp4")])
    end
    expect(lines).to eq([["[download]  42.5% of 3.00MiB", 42.5], ["[download] 100% of 3.00MiB", 100.0]])
    expect(described_class.new("https://x.com/a/status/1").command("/d")).to include(
      "--ignore-config", "--merge-output-format", "mp4", "--paths", "/d", "--", "https://x.com/a/status/1"
    )
  end

  it "says what yt-dlp said went wrong, when it downloads nothing" do
    fake_yt_dlp(%(echo "[twitter] 1: Downloading"; echo "ERROR: [twitter] 1: No video could be found in this tweet" >&2; exit 1))
    Dir.mktmpdir do |dir|
      expect { described_class.new("https://x.com/a/status/1").download(dir) }
        .to raise_error(VideoDownloader::Error, "[twitter] 1: No video could be found in this tweet")
    end
  end

  it "says how it ended, when yt-dlp doesn't say what went wrong" do
    fake_yt_dlp(%(echo "[generic] Extracting URL"; exit 2))
    Dir.mktmpdir do |dir|
      expect { described_class.new("https://example.com").download(dir) }
        .to raise_error(VideoDownloader::Error, "[generic] Extracting URL\nyt-dlp exited with 2")
    end
  end

  it "knows whether there's a yt-dlp" do
    expect(described_class.available?).to be(false) unless system("which", "yt-dlp", out: File::NULL, err: File::NULL)
    fake_yt_dlp("true")
    described_class.reset!
    expect(described_class.available?).to be(true)
  end
end

RSpec.describe VideoDownload do
  include ActiveJob::TestHelper

  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let(:url) { "https://www.youtube.com/shorts/abc123" }

  # The downloader writes a file for the link, or fails as it's told
  def downloads(error: nil)
    allow_any_instance_of(VideoDownloader).to receive(:download) do |_, dir, &block|
      raise VideoDownloader::Error, error if error
      block&.call("[download]  50.0% of 1MiB", 50.0)
      path = File.join(dir, "Short [abc123].mp4")
      File.write(path, "video")
      [path]
    end
  end

  it "is a web address" do
    expect(described_class.start(project, " #{url} ")).to be_persisted
    expect(described_class.start(project, "file:///etc/passwd").errors[:url]).to eq(["isn't a web address"])
    expect(described_class.start(project, "not a link").errors[:url]).to eq(["isn't a web address"])
    expect(described_class.start(project, "").errors[:url]).to include("can't be blank")
    expect(enqueued_jobs.size).to eq(1)
  end

  it "attaches the video it downloads to the project, without a model" do
    downloads
    download = perform_enqueued_jobs { described_class.start(project, url) }.reload
    expect(download).to be_done
    upload = download.uploads.sole
    expect(project.uploads.map(&:id)).to eq([upload.id])
    expect([upload.filename.to_s, upload.content_type, upload.download]).to eq(["Short [abc123].mp4", "video/mp4", "video"])
    expect(upload.blob.metadata).to include("source" => "video_download", "url" => url)
    expect(project.chats).to be_empty
  end

  it "says why it failed, and asks rbbot only when the widget's set to" do
    server.llm_models.create!(model_id: "qwen3:30b", enabled: true)
    downloads(error: "Unsupported URL: https://example.com")
    failed = perform_enqueued_jobs { described_class.start(project, "https://example.com") }.reload
    expect([failed.status, failed.error, failed.chat]).to eq(["failed", "Unsupported URL: https://example.com", nil])

    allow(VideoDownloader).to receive(:available?).and_return(true)
    project.widgets.create!(kind: "download_video").update_settings("on_failure" => "ask")
    asked = perform_enqueued_jobs(only: VideoDownloadJob) { described_class.start(project, "https://example.com") }.reload
    expect(asked.chat.messages.first.content).to include("Download the video at https://example.com", "Unsupported URL", "upload_attachment")
  end

  it "has failed if it stalled, as when overbee restarted during it" do
    download = described_class.start(project, url)
    expect(download).to be_running
    download.update_column(:updated_at, 1.hour.ago)
    expect([download.running?, download.failed?]).to eq([false, true])
    expect(download.failure).to include("stopped without finishing")
  end

  it "asks rbbot in a new chat, only with a model to" do
    download = described_class.create!(project:, url:, status: "failed", error: "HTTP Error 403")
    expect { download.ask_rbbot! }.to raise_error(ArgumentError, "Enable a model on the Models page first")
    server.llm_models.create!(model_id: "qwen3:30b", enabled: true)
    chat = download.ask_rbbot!(auto_run: true)
    expect(download.reload.chat).to eq(chat)
    expect(chat.auto_run).to be(true)
  end

  it "goes with its project" do
    described_class.start(project, url)
    expect { project.destroy }.to change(described_class, :count).by(-1)
  end
end
