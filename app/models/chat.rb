# A chat with rbbot, in a project: its messages, the tools the model called
# in them, and the scripts those ran. The model's reply runs in a
# ChatReplyJob (see ChatReply), which keeps status up to date:
#
# - idle: nothing's happening, and a message can be sent
# - generating: a reply is streaming, or its tools are running
# - waiting: a tool call waits on my approval (see ToolCall)
# - interrupted: overbee restarted, or Stop was pressed, during a reply
# - failed: the model couldn't be asked, and error says why
#
# The model is chosen per chat. Its name is kept on the chat too, since
# deleting a server deletes its models, which leaves llm_model nil.
#
# A chat that's had a Claude model keeps its Claude Code session, which its
# next Claude reply resumes (see ClaudeReply): claude_session_id, the
# server it's on (claude_model_server), and claude_session_message_id, the
# last message recorded while it was in use, so what's been said since
# without it can be given to it, and claude_session_cost_usd, what the
# session would have cost on the API so far, from which each reply's is
# found.
#
# Its effort, picked beside the model, is how hard a Claude model works on
# a reply (claude's --effort). Other models don't use it.
#
# Its title is cut from my first message, and then, if the Models page has
# picked a summarizer, written by it (see ChatTitle), and written again at
# /compact, and when I ask, from the chat's ⋮ menu. Its slug, which the
# rbbot CLI resumes it by, is made from its title each time (see Slug).
# Either can be set by hand there too, which _custom marks, and a model
# never changes it after that; set blank, it's written again. The slugs it
# had before still find it (ChatSlugAlias, see find_by_slug).
#
# A chat can be saved as a draft from the new chat page instead of being
# started. A draft's messages aren't sent to any model: they wait, queued
# (see QueuedMessage), each one removable, until it's started, when it's a
# chat like any other, or until it's used as a template for a new chat,
# which starts with copies of them, leaving the draft as it was. A chat
# that's been started is never a draft again.
class Chat < ApplicationRecord
  STATUSES = %w[idle generating waiting interrupted failed]
  # The model's working on these, or waiting on me to go on (see active_since)
  BUSY_STATUSES = %w[generating waiting]
  TITLE_LENGTH = 80
  # A chat cut short by a restart again within this of being carried on
  # after one is left interrupted, as it may well be what's restarting
  # overbee (see resume_after_restart!)
  RESUME_WINDOW = 20.minutes
  # What starts a message of mine that overbee sent, rather than I typed
  SENT_BY_OVERBEE = "[Sent by overbee, not typed by me.]"
  # My message that carries a reply on after a restart
  RESTART_NOTE = <<~TEXT.squish
    #{SENT_BY_OVERBEE} overbee restarted while you were replying, so your reply was cut short,
    and any tool or script that was running was stopped. overbee is up again, so carry on from where you were.
    First check how things stand: what was running may have finished, or got part way. Don't run anything
    again that may already have happened, such as a deploy, which is what restarts overbee, unless you've
    checked that it didn't.
  TEXT

  # bin/deploy_from_chat's message, once its deploy's done, is let in by one
  # of these, which `bin/rails chat:wake` makes on overbee's machine
  generates_token_for :wake, expires_in: 10.minutes

  class CompactionError < StandardError; end
  class DraftError < StandardError; end

  belongs_to :project
  belongs_to :llm_model, optional: true
  belongs_to :claude_model_server, class_name: "ModelServer", optional: true
  has_many :messages, -> { order(:id) }, dependent: :destroy, inverse_of: :chat
  has_many :tool_calls, through: :messages
  has_many :scripts, -> { order(:id) }, dependent: :nullify
  has_many :queued_messages, -> { order(:id) }, dependent: :delete_all, inverse_of: :chat
  # What each user's typed in it and not sent
  has_many :inputs, class_name: "ChatInput", dependent: :delete_all, inverse_of: :chat
  # The waits the model's set, to be woken by (see ChatWait)
  has_many :waits, -> { order(:id) }, class_name: "ChatWait", dependent: :delete_all, inverse_of: :chat
  # Those that aren't over yet (one at most), to preload for the sidebar
  has_many :pending_waits, -> { waiting }, class_name: "ChatWait", inverse_of: false
  has_many :slug_aliases, class_name: "ChatSlugAlias", dependent: :delete_all, inverse_of: :chat
  # A child chat's parent, whose model started it with spawn_agent, and a
  # parent's children (see AgentReport, and doc/ongoing/sub-agents/index.html)
  belongs_to :parent, class_name: "Chat", optional: true, inverse_of: :children
  has_many :children, -> { order(:id) }, class_name: "Chat", foreign_key: :parent_id, dependent: :nullify, inverse_of: :parent
  # Those not archived, to preload for the sidebar, which nests them
  has_many :active_children, -> { active.order(:id) }, class_name: "Chat", foreign_key: :parent_id, inverse_of: false

  validates :status, inclusion: {in: STATUSES}
  validates :effort, inclusion: {in: ClaudeCli::EFFORTS}
  # Only checked when it's changed by hand (see ChatsController#slug)
  validates :slug, presence: true, uniqueness: {message: "is taken"}, length: {maximum: Slug::MAX_LENGTH},
    format: {with: Slug::FORMAT, message: "uses lowercase letters, digits, . and -"}, if: :slug_changed?

  before_save :name_model, if: :llm_model_id_changed?
  before_save :track_active_since, if: :status_changed?
  before_create :start_with_project_connectors
  after_save :assign_slug, if: -> { slug.nil? && title.present? }
  after_save :record_slug_alias, if: :saved_change_to_slug?
  after_update_commit :broadcast_item
  after_update_commit :broadcast_names, if: -> { saved_change_to_title? || saved_change_to_slug? || saved_change_to_title_custom? || saved_change_to_slug_custom? }
  # Its model, effort and Auto change from the page too, and its title and
  # slug from a job
  after_update_commit :broadcast_status_json, if: -> { saved_change_to_llm_model_id? || saved_change_to_effort? || saved_change_to_auto_run? || saved_change_to_auto_compact? || saved_change_to_archived_at? || saved_change_to_title? || saved_change_to_slug? }
  # ...and its auto-compaction, in its ⋮ menu, as it changes from another tab
  after_update_commit :broadcast_compact_item, if: -> { saved_change_to_auto_compact? || saved_change_to_llm_model_id? }
  # ...and Notify when done
  after_update_commit :broadcast_notify_item, if: :saved_change_to_notify_when_done?

  # The connectors whose tools its model's offered (see Connector), chosen
  # from the Connectors menu below the composer. A new chat starts with its
  # project's, which are the ones its last new chat was given.
  def connectors
    ids = Array(connector_ids)
    ids.empty? ? Connector.none : Connector.where(id: ids).ordered
  end

  # The sidebar's chats, each with its children nested in it: those without
  # a parent, and children whose parent's archived without them
  scope :top_level, -> { where(parent_id: nil).or(where(parent_id: Chat.archived.select(:id))) }
  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }
  scope :recent, -> { order(Arel.sql("coalesce(chats.last_message_at, chats.created_at) DESC"), id: :desc) }
  # The sidebar's order: busy chats first, the one that started last on top,
  # so they keep their places however their messages come in, then the rest
  # by their last message. The sidebar's controller keeps to it as items are
  # broadcast (data-active-since, data-last-at).
  scope :sidebar_order, -> {
    order(Arel.sql("chats.active_since IS NULL, chats.active_since DESC, coalesce(chats.last_message_at, chats.created_at) DESC"), id: :desc)
  }

  # A model's replies stop with overbee. On boot, a reply that was going is
  # marked interrupted, and so are its message and any script it was running.
  # A Claude chat waiting on me is too, since its reply waited in a thread
  # that's gone, and its claude with it (see ClaudeCli.start), so nothing's
  # left to answer. Another chat's waits on, as its reply is run again once
  # I've answered. Returns the ids of the chats it interrupted, for
  # resume_after_restart!.
  def self.interrupt_unfinished!
    interrupted = []
    where(status: "generating").find_each do |chat|
      chat.interrupt!("overbee restarted before it finished.")
      interrupted << chat.id
    end
    where(status: "waiting").includes(llm_model: :model_server).find_each do |chat|
      next unless chat.claude?
      chat.interrupt!("overbee restarted before it was answered.")
      interrupted << chat.id
    end
    Script.where(status: "running").update_all(status: "stopped", note: "overbee restarted while it ran", updated_at: Time.current)
    interrupted
  end

  # Carries on the replies the restart cut short, once overbee's up again
  # and the chats' old Ruby processes are gone (see config/puma.rb), with
  # RESTART_NOTE as my message. Only those interrupt_unfinished! just
  # interrupted: one interrupted before, or stopped, stays as it is.
  def self.resume_after_restart!(ids)
    where(id: ids, status: "interrupted").find_each do |chat|
      chat.resume_after_restart!
    rescue => e
      Rails.logger.error "[overbee] couldn't carry on chat #{chat.id} after the restart: #{e.class}: #{e.message}"
    end
  end

  # Says whether it carried the reply on. Not when it was carried on after a
  # restart within RESUME_WINDOW: a chat that keeps being cut short, by a
  # deploy it runs or a reply that brings overbee down, would restart
  # overbee round and round, so that's logged, as an error, and it's left
  # interrupted for me to see to.
  def resume_after_restart!
    if resumed_after_restart_at&.after?(RESUME_WINDOW.ago)
      Rails.logger.error "[overbee] chat #{id} (#{slug}) was cut short by a restart again, " \
        "#{ActionController::Base.helpers.time_ago_in_words(resumed_after_restart_at)} after it was carried on after one, " \
        "so it's left interrupted rather than carried on again"
      return false
    end
    return false if archived? || !usable_model || !project.host.enabled?
    update!(resumed_after_restart_at: Time.current)
    ask!(RESTART_NOTE)
    Rails.logger.info "[overbee] carried on chat #{id} (#{slug}) after the restart"
    true
  end

  # A chat by its slug, or by one it had before
  def self.find_by_slug(slug)
    find_by(slug: slug.to_s) || ChatSlugAlias.find_by(slug: slug.to_s)&.chat
  end

  # Whether a slug is another chat's, or was
  def self.slug_taken?(slug, except: nil)
    where(slug:).where.not(id: except).exists? || ChatSlugAlias.where(slug:).where.not(chat_id: except).exists?
  end

  # The last chat's model, if it can still be picked
  def self.last_model
    where.not(llm_model_id: nil).order(updated_at: :desc).first&.usable_model
  end

  # Who a message of mine came from (Message#origin), and so who the turn it
  # starts is for (turn_origin): me, typed; the chat's parent's model
  # (message_agent, and the brief spawn_agent starts it with); both, when
  # messages from each went together; or overbee, sent for me, as a wait's
  # and a restart's are, which carry on the turn that was going.
  ORIGINS = %w[me parent both overbee].freeze

  # A message's origin, when it's not given: overbee's, if overbee sent it
  def self.origin_of(content) = content.to_s.start_with?(SENT_BY_OVERBEE) ? "overbee" : "me"

  # The origin of messages sent together
  def self.combined_origin(origins)
    origins = origins.compact.flat_map { (it == "both") ? %w[me parent] : it }
    if origins.include?("parent") then origins.include?("me") ? "both" : "parent"
    elsif origins.include?("me") then "me"
    else "overbee"
    end
  end

  def child? = parent_id.present?

  # Its model's name as people read it, or the name it kept, once its model's gone
  def model_display_name = llm_model&.display_name || llm_model_name

  # Shown in the sidebar within its parent's entry, as a child is while its
  # parent's not archived (see ChatItemComponent)
  def nested? = child? && parent.present? && !parent.archived?

  # Started by its parent's model, as its turn is, so its reply's reported
  # to it (see AgentReport)
  def turn_for_parent? = turn_origin.in?(%w[parent both])

  # Its children the model's replying to, or waiting on my approval
  def busy_children = children.active.where(status: BUSY_STATUSES)

  def archived? = archived_at.present?
  def busy? = status.in?(BUSY_STATUSES)
  # Replied to through claude (see ClaudeReply)
  def claude? = !!llm_model&.model_server&.claude?

  # Each of these projects' chats' state, for the dashboard's markers:
  # waiting if one waits on me, or else generating, by project id
  def self.busy_by_project(project_ids)
    active.where(project_id: project_ids, status: BUSY_STATUSES).distinct.pluck(:project_id, :status)
      .group_by(&:first).transform_values { |pairs| pairs.map(&:last).include?("waiting") ? "waiting" : "generating" }
  end

  # The model's last reply with figures, which the chat shows near its
  # input, since it was last compacted
  def last_reply
    messages.in_context.where(role: "assistant").where.not(output_tokens: nil).last
  end

  # What the next request to the model would take, in tokens: the last
  # reply's context, as its provider counted it, and what's come since,
  # its tool calls' results and the messages after it, estimated from
  # their characters (see LlmModel::CHARS_PER_TOKEN), with adding, the
  # message about to be sent. With no reply counted in context yet, as
  # just after a compaction, it's all estimated.
  def context_estimate(adding: nil)
    reply = last_reply
    reply = nil unless reply&.context_tokens
    after = messages.in_context.includes(:tool_calls)
    after = after.where(id: (reply.id + 1)..) if reply
    characters = after.sum(&:context_characters) + adding.to_s.length
    characters += reply.tool_calls.sum { it.result.to_s.length } if reply
    reply&.context_tokens.to_i + LlmModel.estimate_tokens(characters)
  end

  # Whether the chat's to be compacted before the model's asked again: it's
  # on for the chat and its model, the model has a threshold, and the
  # estimate's at or over it. A chat that's just been compacted isn't again
  # until something new's been said. tokens, if given, is the estimate,
  # worked out by whoever asks.
  def compaction_due?(adding: nil, tokens: nil)
    threshold = auto_compact_threshold or return false
    return false if messages.in_context.last&.compaction?
    (tokens || context_estimate(adding:)) >= threshold
  end

  # The tokens it's compacted at, or nil when it isn't, by itself
  def auto_compact_threshold
    usable_model&.auto_compact_threshold if auto_compact?
  end

  # The model's rate over the chat, in tokens a second
  def average_rate
    messages.where(role: "assistant").average(:tokens_per_second)&.to_f
  end

  # The tool calls waiting on my approval
  def waiting_tool_calls
    tool_calls.where(status: "waiting")
  end

  # The chat's model, if it can still be used
  def usable_model
    llm_model if llm_model&.pickable?
  end

  def title_or_default
    title.presence || (draft? ? "Draft" : "New chat")
  end

  # A title given by hand, which a model won't change, and the slug made
  # from it, unless that's custom. Blank, it's written again.
  def rename!(new_title)
    new_title = new_title.to_s.squish.truncate(TITLE_LENGTH)
    return retitle_later!(reset: :title) if new_title.empty?
    name!(new_title, by_hand: true)
  end

  # A slug given by hand, cleaned as a model's is (see Slug.clean), which a
  # title won't change. Blank, it's made from the title again. Says
  # whether it was saved: one that's taken isn't.
  def reslug!(new_slug)
    new_slug = Slug.clean(new_slug)
    return update(slug: new_slug, slug_custom: true) if new_slug.present?
    update!(slug_custom: false, slug: automatic_slug(title))
  end

  # Writes the title again, and the slug from it, as far as they aren't
  # custom, in a job (see #retitle!). reset is the one that's no longer
  # custom, if either.
  def retitle_later!(reset: nil)
    update!("#{reset}_custom": false) if reset
    ChatTitleJob.perform_later(id)
  end

  # The summarizer's title (see ChatTitle), or else, with no summarizer, my
  # first message, cut, as the title and slug, as far as they aren't custom
  def retitle!
    generated = ChatTitle.generate(self)
    generated ||= messages.where(role: "user").first&.content.to_s.squish.truncate(TITLE_LENGTH).presence
    name!(generated) if generated
  end

  # A title, a model's or one given by hand, as the chat's title, unless
  # it's custom and this isn't by hand, and its slug, unless that's custom.
  # The slug it replaces still finds the chat.
  def name!(new_title, by_hand: false)
    reload
    self.title = new_title if by_hand || !title_custom?
    self.title_custom = true if by_hand
    self.slug = automatic_slug(new_title) unless slug_custom?
    save!
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  # Adds my message and starts the model's reply. Tool calls still waiting
  # on an approval are rejected, since I've said something else instead.
  # Any messages queued are sent first, in the same message. /compact
  # compacts the chat instead. When the chat's due to be compacted by
  # itself (see #compaction_due?), my message is queued, and the chat's
  # compacted first: it's sent, whole, after the summary, once that's
  # written (see #send_queued!). That's returned then, rather than my message.
  # origin is who it's from (see ORIGINS), or else found from its content.
  def ask!(content, origin: nil)
    instructions = Compaction.command(content)
    return compact!(instructions) if instructions
    origin ||= Chat.origin_of(content)
    message = transaction do
      if compact_before?(content)
        queued_messages.create!(content:, origin:)
        begin_compaction(nil, "before_message", adding: content)
      else
        add_message(content, origin)
      end
    end
    started(message)
  end

  # A draft's next message, which waits, unsent, with the others until the
  # draft's started. Its first gives the draft its title meanwhile.
  def add_to_draft!(content)
    raise DraftError, "This chat isn't a draft." unless draft?
    transaction do
      queued = queued_messages.create!(content: content)
      update!(title: content.squish.truncate(TITLE_LENGTH)) if title.nil?
      queued
    end
  end

  # Why a draft can't be started, or used as a new chat's template, now,
  # or nil if it can
  def not_startable
    if !draft? then "This chat isn't a draft."
    elsif archived? then "This chat is archived."
    elsif !usable_model then "Pick another model for this chat first."
    elsif !queued_messages.exists? then "Add a message to the draft first."
    end
  end

  # Starts the draft: it's a chat like any other from then on, and its
  # messages are sent, together, as my first message, as queued ones are.
  # Its title's written again from them, as a new chat's is, unless it's
  # custom. Raises DraftError when it can't be started.
  def start_draft!
    message = transaction do
      reload
      reason = not_startable and raise DraftError, reason
      self.draft = false
      self.title = nil unless title_custom?
      add_message
    end
    started(message)
  end

  # A new chat, with the draft's model, effort and Auto, started with a copy
  # of its messages, as start_draft! would send them. The draft stays as it
  # is, to start another from. Raises DraftError when it can't be used.
  def start_copy!
    reason = not_startable and raise DraftError, reason
    content = queued_messages.map(&:content).join("\n\n")
    copy = project.chats.create!(llm_model: llm_model, effort: effort, auto_run: auto_run, connector_ids: connector_ids)
    copy.ask!(content)
    copy
  end

  # Starts compacting the chat: the model's asked for a summary of what it's
  # given of the chat, which is recorded as a compaction, after which only
  # the summary, and what's said after it, is given to the model (see
  # Message). instructions are mine, for the summary. It's run as a reply
  # (see ChatReply), without tools, and anything I send meanwhile is queued
  # until it's done. Raises CompactionError when the chat can't be
  # compacted now.
  #
  # trigger is what started it, which the chat shows: manual, from the ⋮
  # menu or /compact, or by itself (see #compaction_due?) before_message,
  # mid_reply or overflow. It keeps the estimate then, and the model that's
  # to write the summary, when it isn't the chat's (see
  # #compaction_summarizer).
  def compact!(instructions = nil, trigger: "manual")
    message = transaction { begin_compaction(instructions, trigger) }
    started(message)
  end

  # The model that writes a compaction's summary: the chat's, if the
  # conversation fits it; or else, as when the chat's been switched to a
  # smaller model, the one that wrote the last reply, if it can still be
  # picked and the conversation fits it, on the chat's Claude account if it
  # has one, or else the largest; or else the chat's, which then writes from
  # the records (see ChatReply#compact)
  def compaction_summarizer(estimate = context_estimate)
    model = usable_model
    return model if model.nil? || model.fits?(estimate)
    name = last_reply&.llm_model_name or return model
    others = LlmModel.pickable.where(model_id: name).where.not(id: model.id).select { it.fits?(estimate) }
    others.max_by { [(it.model_server_id == claude_model_server_id) ? 1 : 0, it.compaction_length.to_i] } || model
  end

  # The compaction this chat's reply is to write, if its last message is
  # one that's waiting for its summary
  def pending_compaction
    last = Message.where(chat_id: id).order(:id).last
    last if last&.compacting?
  end

  # The model the chat's next reply is from: a pending compaction's
  # summarizer, if it has one that can still be picked, or else the chat's
  # own, if it can be used
  def reply_model
    summarizer = pending_compaction&.summarizer_model
    summarizer&.pickable? ? summarizer : usable_model
  end

  # Why the chat can't be compacted now, or nil if it can
  def not_compactable
    if archived? then "This chat is archived."
    elsif draft? then "Start the draft first."
    elsif busy? then "Wait until the model's done to compact the chat."
    elsif !usable_model then "Pick another model for this chat first."
    elsif !messages.in_context.where.not(role: "compaction").exists? then "There's nothing to compact yet."
    end
  end

  # The compaction's summary is written: what came before it is compacted,
  # and the chat starts afresh from it, and takes the title written with it
  # (see Compaction), as far as its title and slug aren't custom. A Claude session, which holds the
  # whole conversation, isn't resumed, and skills are activated again as
  # they're needed, since the summary doesn't hold their instructions.
  def compacted!(compaction)
    summary, new_title = Compaction.split_title(compaction.reload.content)
    transaction do
      compaction.update!(content: summary) if new_title
      messages.in_context.where(id: ...compaction.id).update_all(compacted: true, updated_at: Time.current)
      update!(status: "idle", error: nil, activated_skills: [],
        claude_session_id: nil, claude_model_server_id: nil, claude_session_message_id: nil, claude_session_cost_usd: nil)
    end
    compaction.reload.broadcast_replace
    broadcast_status
    name!(new_title) if new_title
    carry_on!(compaction) if compaction.trigger.in?(Compaction::CARRIES_ON)
  end

  # A reply cut short to compact the chat, mid-reply or as it overflowed,
  # carries on by itself, with my message saying so (Compaction.carry_on),
  # and what's queued meanwhile with it. Unless the chat was compacted just
  # before as well, with no reply of the model's since, which would go round
  # in a circle, so it's stopped.
  def carry_on!(compaction)
    previous = messages.where(role: "compaction", interrupted: false).where(id: ...compaction.id).last
    if previous && !messages.where(role: "assistant", id: previous.id..compaction.id).where.not(output_tokens: nil).exists?
      update!(status: "failed", error: "The chat was compacted twice in a row without the model getting anywhere, so it was stopped. Send a message to go on.")
      return broadcast_status
    end
    return if archived? || !usable_model
    ask!([Compaction.carry_on(my_last_message&.content, compaction.trigger), agents_note].compact.join("\n\n"))
  end

  # What the summary may have left out: its agents that aren't done, which
  # it's waiting on
  def agents_note
    working = busy_children.pluck(:slug)
    asking = children.active.where(awaiting_parent: true).pluck(:slug)
    notes = [("still working: #{working.map { "`#{it}`" }.join(", ")}" if working.any?),
      ("waiting for your answer: #{asking.map { "`#{it}`" }.join(", ")}" if asking.any?)].compact
    "Your agents #{notes.join("; ")}." if notes.any?
  end

  # The last message I typed, rather than overbee sent for me
  def my_last_message
    messages.where(role: "user").where.not("content LIKE ?", "[Sent by%").last
  end

  # A compaction that stopped or failed before its summary was written is
  # marked so, and left out of what the model's given, which is as it was
  def abandon_compaction!
    compaction = Message.where(chat_id: id).order(:id).last
    return unless compaction&.compacting?
    compaction.update!(interrupted: true, compacted: true)
    ActiveRecord.after_all_transactions_commit { compaction.broadcast_replace }
  end

  # Keeps a message I've sent while the model replies, which the reply
  # gives the model as soon as it can take it (see #steer!), or that's sent
  # once the reply's done, unless it's done already
  def queue!(content, origin: nil)
    queued = queued_messages.create!(content:, origin: origin || Chat.origin_of(content))
    send_queued!
    queued
  end

  # A message from another chat's model, its parent's or its agent's:
  # queued, and sent as #queue! does, but at once too when the model's last
  # reply failed or was stopped, as my message would be. Queuing it first
  # and sending in send_queued!'s transaction means two at once, as two
  # agents' reports, can't start two replies.
  def deliver!(content, origin: nil)
    queued = queued_messages.create!(content:, origin: origin || Chat.origin_of(content))
    send_queued!(statuses: STATUSES - BUSY_STATUSES)
    queued
  end

  # Gives the reply that's going a message I've queued, where the model can
  # take one: after a round of tool calls, or once it's answered, when it
  # goes on to answer that too. It's my message in the chat from then on,
  # rather than queued, unless I've cancelled it meanwhile, when this is
  # nil. The block, the reply handing it to the model, runs in the same
  # transaction, so one it can't hand over stays queued. (The message isn't
  # made through the chat's messages, which would keep one rolled back.)
  def steer!(queued)
    message = transaction do
      next unless queued.take!
      origin = queued.origin || Chat.origin_of(queued.content)
      update!(last_message_at: Time.current, **turn_attributes(origin, joining: turn_origin))
      Message.create!(chat: self, role: "user", content: queued.content, origin:).tap { yield it if block_given? }
    end
    message&.broadcast_append
    message
  end

  # Sends every message queued, together, as one message, once a reply's
  # ended without waiting on me (ChatReplyJob), with any the model wasn't
  # given as it went. A reply that's stopped or failed leaves them queued,
  # to go with my next message, or be cancelled.
  # Checked and sent in one transaction, which SQLite runs one at a time, so
  # a reply ending as I queue one can't leave it behind, or send it twice.
  #
  # When the chat's due to be compacted by itself, with them, it's compacted
  # instead, and they're sent once that's done, as this is called again at
  # the end of every reply, the compaction's too.
  def send_queued!(statuses: %w[idle])
    message = transaction do
      reload
      next unless status.in?(statuses) && !draft? && !archived? && usable_model && queued_messages.exists?
      queued = queued_messages.map(&:content).join("\n\n")
      compact_before?(queued) ? begin_compaction(nil, "before_message", adding: queued) : add_message
    end
    started(message) if message
  end

  # Records my decision on a tool call that waits for it, and carries the
  # reply on once nothing else waits. Each is a single UPDATE on what's in
  # the database, so a second click, or a second tab, can't answer a call
  # twice or start a second reply. A Claude chat's reply is still running,
  # waiting in its thread for the decision (see ClaudeReply), so it's only
  # told to go on; any other's ended to wait, and is run again.
  def decide!(tool_call, decision, reason = nil)
    decided = ToolCall.where(id: tool_call.id, status: "waiting", decision: nil)
      .update_all(decision: decision, reason: reason.presence, updated_at: Time.current)
    return false if decided.zero?
    tool_call.reload.message.broadcast_replace
    if waiting_tool_calls.where(decision: nil).none?
      ChatReply.awaits_decisions?(id) ? answered! : resume!
    end
    true
  end

  def resume!
    ChatReplyJob.perform_later(id) if change_status!("waiting", "generating")
  end

  # A reply that waits in its thread for my decision, as a Claude chat's
  # does, has asked for one
  def await_approval!
    change_status!("generating", "waiting")
  end

  # ...and goes on, once nothing else waits on me
  def answered!
    change_status!("waiting", "generating") if waiting_tool_calls.where(decision: nil).none?
  end

  # Stops the reply that's running, or one waiting on an approval, or one
  # whose job never started
  def stop!
    return if ChatReply.stop(id)
    case status
    when "waiting"
      transaction do
        close_open_tool_calls("Stopped before it ran.")
        update!(status: "idle")
      end
    when "generating" then interrupt!("Stopped.")
    else return
    end
    messages.last&.broadcast_replace
    broadcast_status
    AgentReport.deliver_if_due(self)
  end

  # The reply stopped part way: its last message was cut short, unless it
  # had finished and asked for tools that had all run
  def interrupt!(note = "Interrupted before it finished.")
    transaction do
      last = messages.last
      if last&.role == "assistant" && (last.tool_calls.none? || last.tool_calls.any?(&:open?))
        last.update!(interrupted: true)
      end
      close_open_tool_calls(note)
      abandon_compaction!
      update!(status: "interrupted")
    end
  end

  # Its wait's cancelled too, since nothing's to be woken, and its children
  # are archived with it
  def archive!
    transaction do
      waits.waiting.each(&:cancel!)
      update!(archived_at: Time.current)
      children.active.each(&:archive!)
    end
  end

  # The wait the model's set that isn't over yet, if there is one
  def pending_wait = waits.waiting.last

  # Whether the model's waiting to be woken, from pending_waits if they're
  # preloaded (the sidebar's list)
  def waiting_on_wait? = pending_waits.loaded? ? pending_waits.any? : pending_waits.exists?

  # ...and its children with it
  def unarchive!
    transaction do
      update!(archived_at: nil)
      children.archived.each(&:unarchive!)
    end
  end

  # Gives every tool call that hasn't finished a result, so the
  # conversation can go on. Their messages are broadcast again once that's
  # committed, or a page and the CLI would go on showing them queued or
  # running, as a reply that failed after its last broadcast left them.
  def close_open_tool_calls(result, statuses: ToolCall::OPEN)
    calls = tool_calls.where(status: statuses).to_a
    calls.each { it.update!(status: "stopped", result: result) }
    message_ids = calls.map(&:message_id).uniq
    return if message_ids.empty?
    ActiveRecord.after_all_transactions_commit { Message.where(id: message_ids).includes(:chat).each(&:broadcast_replace) }
  end

  # Its status, approvals and token figures, on its page
  def broadcast_status
    broadcast_replace_to self, target: ChatStatusComponent.target(self), renderable: ChatStatusComponent.new(chat: self)
    broadcast_status_json
  end

  # ...and to the CLI, as JSON (ChatChannel)
  def broadcast_status_json
    ChatChannel.broadcast_to(self, ChatPayload.status_event(fresh))
  end

  # Its entry in the project page's sidebar, as it's saved now: for its
  # state, or as its wait starts or ends (ChatWait#broadcast)
  def replace_item
    broadcast_replace_to [project, :chats], target: ChatItemComponent.target(self), renderable: ChatItemComponent.new(chat: fresh)
  end

  private

  # My message, after what's queued, in the caller's transaction
  def add_message(content = nil, origin = nil)
    queued = queued_messages.reload.to_a
    origin = Chat.combined_origin([*queued.map { it.origin || Chat.origin_of(it.content) }, (origin || Chat.origin_of(content) if content)])
    content = [*queued.map(&:content), content].compact_blank.join("\n\n")
    queued_messages.destroy_all
    close_open_tool_calls("I sent a message instead of answering.")
    summarize_first_message if title.nil?
    self.title ||= content.squish.truncate(TITLE_LENGTH)
    update!(status: "generating", error: nil, last_message_at: Time.current, **turn_attributes(origin))
    messages.create!(role: "user", content:, origin:)
  end

  # Who the turn's for, as a message from origin starts it, or joins it, the
  # turn that's going (see ORIGINS): overbee's carries the turn on, as it
  # was. Mine or the parent's answers a question the chat asked its parent.
  def turn_attributes(origin, joining: nil)
    return {} if origin == "overbee"
    {turn_origin: joining ? Chat.combined_origin([joining, origin]) : origin, awaiting_parent: false}
  end

  # Whether the chat's to be compacted before my message goes, as it's due,
  # with it, and can be now
  def compact_before?(content)
    compaction_due?(adding: content) && not_compactable.nil?
  end

  # The compaction's started, in the caller's transaction (see #compact!),
  # before adding, my message, is sent
  def begin_compaction(instructions, trigger, adding: nil)
    reload
    reason = not_compactable and raise CompactionError, reason
    close_open_tool_calls("The chat was compacted instead.")
    update!(status: "generating", error: nil, last_message_at: Time.current)
    create_compaction(instructions, trigger, adding)
  end

  # A compaction, about to be written, in the caller's transaction
  def create_compaction(instructions, trigger, adding = nil)
    summarizer = compaction_summarizer
    estimate = context_estimate(adding:)
    other = summarizer unless summarizer == usable_model
    messages.create!(role: "compaction", llm_model_name: other&.label || llm_model_name, instructions: instructions.to_s.strip.presence,
      trigger: trigger, trigger_tokens: (estimate unless trigger == "manual"), summarizer_model: other)
  end

  def started(message)
    project.touch_access!
    message.broadcast_append
    broadcast_status
    ChatReplyJob.perform_later(id)
    message
  end

  # As a single UPDATE, if it's still from, so whatever else changed it
  # meanwhile (Stop, a decision, another tab) wins. Says whether it did.
  def change_status!(from, to)
    changed = Chat.where(id: id, status: from).update_all(status: to, error: nil, updated_at: Time.current)
    return false if changed.zero?
    reload
    replace_item
    broadcast_status
    true
  end

  # Its entry in the project page's sidebar: put in the active chats when
  # it's started or had a message, and moved to its place there by the
  # sidebar's controller (see sidebar_order), taken out when it's archived,
  # and otherwise replaced, for its title and state. It's rendered as it's
  # saved, since the reply loop's copy of the chat doesn't know the title a
  # job wrote meanwhile, and would put the old one back.
  def broadcast_item
    return broadcast_family_item if nested?
    stream = [project, :chats]
    item = ChatItemComponent.target(self)
    if saved_change_to_archived_at? && archived?
      broadcast_remove_to stream, target: item
    elsif saved_change_to_archived_at? || saved_change_to_last_message_at? || saved_change_to_active_since?
      broadcast_prepend_to stream, target: ActionView::RecordIdentifier.dom_id(project, :active_chats), renderable: ChatItemComponent.new(chat: fresh)
    elsif saved_change_to_status? || saved_change_to_title?
      replace_item
    end
  end

  # A child's entry is nested in its parent's, which is replaced whole, for
  # its children's markers, as is the parent's spawn_agent call, which shows
  # the child's state
  def broadcast_family_item
    return unless saved_change_to_archived_at? || saved_change_to_last_message_at? || saved_change_to_active_since? ||
      saved_change_to_status? || saved_change_to_title? || saved_change_to_awaiting_parent?
    parent.replace_item
    ToolCall.find_by(id: spawned_by_tool_call_id)&.message&.broadcast_replace
  end

  # The chat as it's saved now, or this copy if it's gone
  def fresh
    Chat.find_by(id: id) || self
  end

  # When it became busy, kept while it's generating or waiting on me, and
  # cleared once it's not
  def track_active_since
    if busy?
      self.active_since ||= Time.current
    else
      self.active_since = nil
    end
  end

  def name_model
    self.llm_model_name = llm_model&.label if llm_model
  end

  # Unless it's given its own. A child has its parent's, or some of them,
  # however few that is (see Rbbot::Tools::SpawnAgent).
  def start_with_project_connectors
    self.connector_ids = Array(project.connector_ids) if Array(connector_ids).empty? && !child?
  end

  # Another chat may take the same one meanwhile, which the index turns away
  def assign_slug
    update_column(:slug, automatic_slug(title))
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  # A slug made from a title, unless another chat has it, or had it. One it
  # had itself is fine.
  def automatic_slug(from_title)
    base = Slug.from_title(from_title) || "chat-#{id}"
    Slug.unused(base) { Chat.slug_taken?(it, except: id) }
  end

  # The slug it had still finds it, and the one it has now is no other
  # chat's alias, nor its own
  def record_slug_alias
    old_slug, new_slug = saved_change_to_slug
    ChatSlugAlias.where(slug: new_slug).delete_all
    ChatSlugAlias.create!(chat: self, slug: old_slug) if old_slug.present?
  end

  # The title the summarizer writes, once my first message is in, if
  # there's one to write it
  def summarize_first_message
    ActiveRecord.after_all_transactions_commit { ChatTitleJob.perform_later(id) } if LlmModel.summarizer
  end

  def broadcast_compact_item
    broadcast_replace_to self, target: ChatCompactItemComponent.target(self), renderable: ChatCompactItemComponent.new(chat: self)
  end

  def broadcast_notify_item
    broadcast_replace_to self, target: ChatNotifyItemComponent.target(self), renderable: ChatNotifyItemComponent.new(chat: self)
  end

  # Its title and slug in its ⋮ menu, as a job writes them
  def broadcast_names
    broadcast_replace_to self, target: ChatNamesComponent.target(self), renderable: ChatNamesComponent.new(chat: self)
  end
end
