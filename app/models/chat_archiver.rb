# Archives the chats nobody's used in a while, so a project's list keeps to
# what's current. A project's KEEP most recent active chats are never
# archived. Past them, a chat is once its last message (or its start, for a
# draft) is STALE_AFTER old, unless its model's replying or waiting on me
# (generating, waiting) or it has a wait set. Run every CHECK_EVERY by
# ChatArchiver.monitor, a thread from boot. Archiving's the same as by hand,
# so a chat's unarchived the same way.
class ChatArchiver
  KEEP = 25
  STALE_AFTER = 1.week
  CHECK_EVERY = 1.hour
  BUSY = %w[generating waiting].freeze

  # Archives every project's stale chats, returning how many were
  def self.run!(now: Time.current)
    Project.find_each.sum { archive_stale!(it, now:) }
  end

  # Archives the project's stale chats, returning how many were
  def self.archive_stale!(project, now: Time.current)
    stale(project, now:).to_a.count do |chat|
      chat.reload
      next false if chat.archived? || chat.status.in?(BUSY)

      chat.archive!
      true
    end
  end

  # The project's chats that can be archived, past its KEEP most recent. A
  # parent's children go with it (Chat#archive!), so a child isn't archived
  # on its own, and a parent isn't while any of its children is in use.
  def self.stale(project, now: Time.current)
    chats = project.chats.active.top_level
    kept = chats.recent.limit(KEEP).select(:id)
    in_use = project.chats.active.where.not(parent_id: nil)
      .where("chats.status IN (?) OR chats.id IN (?) OR coalesce(chats.last_message_at, chats.created_at) > ?",
        BUSY, ChatWait.waiting.select(:chat_id), now - STALE_AFTER)
    chats.where.not(id: kept)
      .where.not(status: BUSY)
      .where.not(id: ChatWait.waiting.select(:chat_id))
      .where.not(id: in_use.select(:parent_id))
      .where("coalesce(chats.last_message_at, chats.created_at) <= ?", now - STALE_AFTER)
  end

  # The check, every CHECK_EVERY, on a thread of its own, from boot
  def self.monitor
    @monitor ||= Thread.new do
      Thread.current.name = "chat-archiver"
      loop do
        Rails.application.executor.wrap { run! }
      rescue => e
        Rails.logger.warn "[overbee] archiving stale chats failed: #{e.class}: #{e.message}"
      ensure
        sleep CHECK_EVERY
      end
    end
  end
end
