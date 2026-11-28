# A resident Ruby process on a host (see Rbbot::Resident): a chat's, which
# runs its model's scripts, or a project's, for its REPL. A record is one
# process's life, from the script or REPL that started it until it's
# stopped or found gone, so a chat's earlier records say what its new
# process lost.
#
# Each script's result updates its record. A check every minute (see
# .monitor) asks each host with running processes about them, reading
# their memory, and marks those that are gone. When overbee boots, every
# process it has a record of is stopped (.stop_all!): a process shouldn't
# outlive a change to how they work.
class RubyProcess < ApplicationRecord
  STATUSES = %w[running stopped gone]
  # How often running processes are checked on
  CHECK_EVERY = 1.minute

  belongs_to :host
  belongs_to :project, optional: true
  belongs_to :chat, optional: true
  has_many :scripts, dependent: :nullify

  validates :name, :started_at, presence: true
  validates :status, inclusion: {in: STATUSES}

  scope :running, -> { where(status: "running") }
  scope :newest_first, -> { order(started_at: :desc, id: :desc) }

  after_commit :broadcast

  # The record of the process a script ran in, from what the process said
  # about itself in the result, made the first time it's seen. A new one
  # means any older one of the same name on the host is gone.
  def self.track!(host:, name:, info:, chat: nil, project: nil)
    return if info.blank?
    started_at = Time.iso8601(info["started_at"])
    process = find_or_initialize_by(host:, name:, pid: info["pid"], started_at:)
    if process.new_record?
      where(host:, name:).running.where.not(id: process.id).find_each { |old| old.update!(status: "gone") }
    end
    process.update!(chat:, project: project || chat&.project, ruby: info["ruby"], status: "running",
      scripts_count: info["scripts"].to_i, memory: info["memory"], repl: !!info["repl"], last_activity_at: Time.current)
    process
  rescue ArgumentError
    nil
  end

  # What the model's told when a script started a fresh process: that
  # nothing earlier scripts defined is there any more
  def fresh_note
    earlier = chat && RubyProcess.where(chat:).where.not(id:).where(started_at: ...started_at).newest_first.first
    if earlier
      "This script started a new Ruby process for the chat. The one before, started #{ActionController::Base.helpers.time_ago_in_words(earlier.started_at)} ago, " \
        "which ran #{earlier.scripts_count} #{"script".pluralize(earlier.scripts_count)}, is gone, and so is everything " \
        "its scripts defined: load again what you need."
    else
      "This script started the chat's Ruby process. What scripts define stays for the next ones."
    end
  end

  # Ends the process on its host, and marks it stopped
  def stop!
    Rbbot::Resident.shutdown(host, name)
    update!(status: "stopped")
  end

  def running? = status == "running"
  def title = chat&.title.presence || (chat ? "Chat #{chat.id}" : "Project")

  # Checks the running processes of each host: those still there have
  # their memory and counts updated, and the rest are marked gone
  def self.check_all!
    running.includes(:host).group_by(&:host).each { |host, records| check_host(host, records) }
  end

  def self.check_host(host, records)
    return if !host.enabled? || host.offline?
    reported = Rbbot::Resident.processes(host) or return
    by_name = reported.index_by { |process| process["name"] }
    records.each do |record|
      info = by_name[record.name]
      if info && info["pid"] == record.pid
        record.update!(memory: info["memory"], scripts_count: info["scripts"].to_i, repl: !!info["repl"])
      else
        record.update!(status: "gone")
      end
    end
  end

  # Stops every process overbee has on each host it knows of one on, and
  # this machine, and marks every record gone. At boot, so none outlives a
  # deploy.
  def self.stop_all!
    hosts = Host.enabled.select { |host| host.local? || running.exists?(host:) }
    hosts.each do |host|
      Array(Rbbot::Resident.processes(host)).each { |process| Rbbot::Resident.shutdown(host, process["name"]) }
    rescue => e
      Rails.logger.warn "[overbee] couldn't stop the Ruby processes on #{host.name}: #{e.class}: #{e.message}"
    end
    running.find_each { |record| record.update!(status: "gone") }
  end

  # The check, every CHECK_EVERY, on a thread of its own, from boot
  def self.monitor
    @monitor ||= Thread.new do
      Thread.current.name = "ruby-process-monitor"
      loop do
        sleep CHECK_EVERY
        Rails.application.executor.wrap { check_all! if running.exists? }
      rescue => e
        Rails.logger.warn "[overbee] checking Ruby processes failed: #{e.class}: #{e.message}"
      end
    end
  end

  private

  # The project's sidebar and the dashboard list running processes
  def broadcast
    RubyProcessesBroadcast.changed(self)
  end
end
