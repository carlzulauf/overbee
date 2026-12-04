namespace :chat do
  # Sends a message, read from stdin, to one of this overbee's chats,
  # through its server (see ChatWake): bin/deploy_from_chat runs it over SSH
  # once its deploy's done. INSTANCE and CHAT are the chat's
  # OVERBEE_INSTANCE and OVERBEE_CHAT_ID.
  desc "Send a message, from stdin, to chat CHAT of overbee INSTANCE, starting the model's reply"
  task wake: :environment do
    wake = ChatWake.new(instance: ENV.fetch("INSTANCE"), chat_id: ENV.fetch("CHAT"), content: $stdin.read)
    answer = wake.deliver!
    puts answer["queued_message"] ? "Queued for chat #{ENV["CHAT"]}, which was replying" : "Sent to chat #{ENV["CHAT"]}"
  rescue ChatWake::Error, KeyError => e
    abort "chat:wake: #{e.message}"
  end

  # Writes every active chat's title and slug again with the summarizer
  # (see Chat#retitle!), as far as they aren't custom, one chat at a time,
  # every time it's run. Without a summarizer, they're cut from each chat's
  # first message again.
  desc "Write the titles and slugs of every active chat again with the summarizer model"
  task summarize: :environment do
    model = LlmModel.summarizer
    puts model ? "Summarizing with #{model.display_name}" : "No summarizer is picked on the Models page, so titles are cut from first messages"
    Chat.active.where.not(title: nil).order(:id).find_each do |chat|
      if chat.title_custom? && chat.slug_custom?
        puts "#{chat.id}: kept, custom: #{chat.title}"
        next
      end
      chat.retitle!
      chat.reload
      puts "#{chat.id}: #{chat.slug} · #{chat.title}"
    rescue ChatTitle::Error => e
      puts "#{chat.id}: failed: #{e.message}"
    end
  end
end
