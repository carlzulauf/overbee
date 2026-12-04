# When a chat's reply, cut short by overbee restarting, was last carried on
# once overbee was up again (see Chat.resume_after_restart!), so one that's
# cut short again soon after, as by a deploy it ran itself, isn't carried on
# round and round.
class AddResumedAfterRestartAtToChats < ActiveRecord::Migration[8.1]
  def change
    add_column :chats, :resumed_after_restart_at, :datetime
  end
end
