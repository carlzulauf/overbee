# Keeps the lists of running Ruby processes up to date as one changes:
# the project's, in its chats' sidebar, and every project's, on the
# dashboard. Each is replaced whole, as rows come and go.
module RubyProcessesBroadcast
  def self.changed(process)
    if process.project
      Turbo::StreamsChannel.broadcast_replace_to [process.project, :chats],
        target: ActionView::RecordIdentifier.dom_id(process.project, :ruby_processes),
        partial: "ruby_processes/sidebar", locals: {project: process.project}
    end
    Turbo::StreamsChannel.broadcast_replace_to :ruby_processes, target: "ruby_processes", partial: "ruby_processes/dashboard"
  rescue => e
    Rails.logger.warn "[overbee] couldn't broadcast Ruby processes: #{e.class}: #{e.message}"
  end
end
