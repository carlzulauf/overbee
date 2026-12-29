# A wait the model set with the wait tool (Rbbot::Tools::Wait): it ends
# its turn, and overbee wakes the chat with a message of mine once it's
# over, which starts the model's next reply, with the note it left itself.
# A script can't wait that long, as scripts time out, and a reply that
# waited in its thread would hold it, and the chat, and be cut short by a
# restart.
#
# It's over at wake_at, or sooner when it has a condition: Ruby the model
# wrote, approved when it set the wait, which is run on the chat's host,
# in the project's directory, every check_every seconds, as a script of its
# own (not in the chat's Ruby process, which may be gone by then), and is
# over once its last value is truthy. Its last output goes in the message.
# A condition that fails ERROR_LIMIT checks in a row ends the wait too, so
# a typo doesn't wait a year.
#
# It's kept in the database, so a restart loses nothing, and checked on
# by ChatWait.monitor, a thread from boot. My messages meanwhile don't end
# it: I can talk the work over with the model and it still wakes when it's
# due. Each chat has one waiting at most: setting another replaces it. The
# chat page shows it, with buttons to wake the model now or cancel it.
#
# - waiting: not over yet
# - woke: over, and the chat's been sent its message (woke_because says
#   why: time, condition, error or now, when I woke it from the page)
# - cancelled: I cancelled it, or the model did, or its chat was archived
# - replaced: the model set another
class ChatWait < ApplicationRecord
  STATUSES = %w[waiting woke cancelled replaced].freeze
  # The longest a wait can be
  LONGEST = 365.days
  # Seconds between checks of a condition: at least, by default and at most
  EVERY = (15..3600)
  DEFAULT_EVERY = 60
  # How long a check may take, in seconds, before it's stopped and failed
  CHECK_TIMEOUT = 60
  # Checks that fail in a row (raise, exit otherwise, time out) before the
  # wait ends, and the model's told why
  ERROR_LIMIT = 3
  # What a check exits with when its condition isn't true yet
  NOT_YET = 99
  # How often the monitor looks for waits that are due, in seconds
  TICK = 10
  # How much of a check's output is kept, and given in the message
  OUTPUT_LIMIT = 4.kilobytes

  # How a check went: met says the condition's true, error that the check
  # failed, and output what it printed (stdout, then stderr). From a
  # Runner::Result, or the Script the wait tool's first check recorded.
  Check = Data.define(:met, :error, :output) do
    def self.from(result)
      output = [result.stdout, result.stderr].compact_blank.join("\n").strip
      output = "#{output[0, OUTPUT_LIMIT]}\n… (cut short)" if output.length > OUTPUT_LIMIT
      ran = result.status.to_s == "ran"
      met = ran && result.exit_status == 0
      not_yet = ran && result.exit_status == NOT_YET
      new(met:, error: (describe_failure(result) unless met || not_yet), output:)
    end

    def self.describe_failure(result)
      case result.status.to_s
      when "timed_out" then "it took too long, and was stopped"
      when "ran" then "it exited #{result.exit_status}"
      else "it #{result.status.to_s.humanize(capitalize: false)}"
      end
    end
  end

  belongs_to :chat
  belongs_to :tool_call, optional: true

  validates :note, presence: true
  validates :status, inclusion: {in: STATUSES}

  scope :waiting, -> { where(status: "waiting") }

  after_commit :broadcast

  # The condition as a script on its own: it exits 0 once the condition's
  # last value is truthy, NOT_YET while it isn't, and otherwise as it
  # fails. A condition that exits itself exits as it says.
  def self.check_source(condition)
    "exit((begin\n#{condition.chomp}\nend) ? 0 : #{NOT_YET})\n"
  end

  # Runs a condition once, on host, in directory, as plain Ruby: without
  # rbbot's extensions, whose gems a host's own ruby may not have (a script
  # of the model's runs in its chat's process, whose ruby has them), which
  # would only add their warnings to every check's output, and ActiveSupport
  # to the time each takes. Returns a Check.
  def self.run_check(host, directory, condition)
    run = Rbbot::Runner.new(host, directory, timeout: CHECK_TIMEOUT).start(check_source(condition))
    Check.from(run.wait)
  end

  # Sets a wait on chat, replacing the one it had
  def self.start!(chat:, note:, minutes:, condition: nil, every: nil, tool_call_id: nil, now: Time.current)
    every = (every || DEFAULT_EVERY).to_i.clamp(EVERY) if condition
    transaction do
      chat.waits.waiting.each { it.update!(status: "replaced", ended_at: now) }
      chat.waits.create!(note:, wake_at: now + minutes.to_f.minutes, condition: condition.presence, check_every: every,
        next_check_at: (now + every if condition), tool_call_id:)
    end
  end

  # The check, every TICK, on a thread of its own, from boot
  def self.monitor
    @monitor ||= Thread.new do
      Thread.current.name = "chat-wait-monitor"
      loop do
        sleep TICK
        Rails.application.executor.wrap { tick }
      rescue => e
        Rails.logger.warn "[overbee] checking chat waits failed: #{e.class}: #{e.message}"
      end
    end
  end

  # Wakes the chats whose waits are over, and starts the checks that are
  # due, each on a thread of its own, as one may take a while
  def self.tick(now: Time.current)
    waiting.where(wake_at: ..now).find_each { it.wake!("time") }
    waiting.where.not(condition: nil).where(next_check_at: ..now).find_each do |wait|
      in_background(wait) { wait.check! } if wait.claim_check!(now)
    end
  end

  # Runs a wait's check on a thread of its own
  def self.in_background(wait)
    Thread.new do
      Thread.current.name = "chat-wait-check-#{wait.id}"
      Rails.application.executor.wrap { yield }
    rescue => e
      Rails.logger.warn "[overbee] checking chat wait #{wait.id} failed: #{e.class}: #{e.message}"
    end
  end

  def waiting? = status == "waiting"

  # Puts the next check off past the time this one could take, as a single
  # UPDATE, so a second tick doesn't start the same check. Says whether
  # this one's to run it.
  def claim_check!(now = Time.current)
    claimed = ChatWait.waiting.where(id:, next_check_at:)
      .update_all(next_check_at: now + check_every + CHECK_TIMEOUT, updated_at: now)
    claimed == 1
  end

  # Runs the condition, and wakes the chat once it's true, or it's failed
  # ERROR_LIMIT times in a row
  def check!
    project = chat.project
    check = self.class.run_check(project.host, project.directory, condition)
    now = Time.current
    failed = check.error ? failed_checks + 1 : 0
    return unless ChatWait.waiting.where(id:).update_all(checks_count: checks_count + 1, failed_checks: failed,
      last_checked_at: now, last_output: check.output, next_check_at: now + check_every, updated_at: now) == 1
    reload
    if check.met
      wake!("condition")
    elsif failed >= ERROR_LIMIT
      wake!("error", error: check.error)
    else
      broadcast
    end
  end

  # Ends the wait, and sends the chat its message, which starts the model's
  # reply, or waits in its queue while one's going, or its model can't be
  # used. As a single UPDATE, so it's sent once, whatever else ends it at
  # the same moment. Says whether it did.
  def wake!(because, error: nil)
    now = Time.current
    return false unless ChatWait.waiting.where(id:).update_all(status: "woke", woke_because: because, ended_at: now, updated_at: now) == 1
    reload
    broadcast
    current = chat.reload
    return true if current.archived? || current.draft?
    content = message(error:)
    if current.busy? || !current.usable_model
      current.queue!(content)
    else
      current.ask!(content)
    end
    Rails.logger.info "[overbee] chat #{chat_id} (#{current.slug}) woken by its wait #{id} (#{because})"
    true
  rescue => e
    # Logged, rather than raised, so the monitor goes on to the other waits
    # that are due
    Rails.logger.error "[overbee] couldn't wake chat #{chat_id} for its wait #{id}: #{e.class}: #{e.message}"
    true
  end

  # Ends it without waking the chat. Says whether it was still waiting.
  def cancel!
    now = Time.current
    cancelled = ChatWait.waiting.where(id:).update_all(status: "cancelled", ended_at: now, updated_at: now) == 1
    reload.broadcast if cancelled
    cancelled
  end

  # My message that wakes the model
  def message(error: nil)
    output = "\n\nThe condition's last output:\n\n```\n#{last_output.gsub("```", "'''")}\n```" if condition && last_output.present?
    <<~TEXT.strip
      #{Chat::SENT_BY_OVERBEE} The wait you set at #{clock(created_at)} is over: #{reason(error)}.
      Your note for when it ended: #{note}#{output}

      Carry on from where you left off.
    TEXT
  end

  # A time as the model and I read it: the machine's own time, with the
  # date too when it's not today, and the year when it's not this year
  def clock(time)
    local = time.localtime
    today = Time.current.localtime.to_date
    if local.to_date == today then local.strftime("%H:%M %Z")
    elsif local.year == today.year then local.strftime("%b %-d %H:%M %Z")
    else local.strftime("%b %-d %Y %H:%M %Z")
    end
  end

  def checks_in_words = "#{checks_count} #{"check".pluralize(checks_count)}"

  # On the chat's page, to the CLI, in the chat's JSON, and in the sidebar,
  # whose item shows a chat that's waiting
  def broadcast
    broadcast_replace_to chat, target: ChatWaitComponent.target(chat), renderable: ChatWaitComponent.new(chat:)
    chat.broadcast_status_json
    chat.replace_item
  end

  private

  def reason(error)
    case woke_because
    when "condition" then "its condition came true at #{clock(ended_at)}, after #{checks_in_words}"
    when "error" then "its condition failed #{ERROR_LIMIT} checks in a row, the last because #{error || "it failed"}, so it stopped checking at #{clock(ended_at)}"
    when "now" then "I woke you early, at #{clock(ended_at)}#{", after #{checks_in_words} of its condition" if condition}"
    else "its time ran out at #{clock(ended_at)}#{", and its condition hadn't come true after #{checks_in_words}" if condition}"
    end
  end
end
