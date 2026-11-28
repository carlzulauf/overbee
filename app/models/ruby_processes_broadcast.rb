# Keeps the lists of a project's running Ruby processes up to date as one
# changes: in its chats' sidebar, and on its dashboard. Each is replaced
# whole, as rows come and go.
module RubyProcessesBroadcast
  def self.changed(process)
    project = process.project or return
    Turbo::StreamsChannel.broadcast_replace_to [project, :chats],
      target: ActionView::RecordIdentifier.dom_id(project, :ruby_processes),
      partial: "ruby_processes/sidebar", locals: {project:}
    Turbo::StreamsChannel.broadcast_replace_to [project, :ruby_processes],
      target: ActionView::RecordIdentifier.dom_id(project, :ruby_processes_card),
      partial: "ruby_processes/dashboard", locals: {project:}
  rescue => e
    Rails.logger.warn "[overbee] couldn't broadcast Ruby processes: #{e.class}: #{e.message}"
  end
end
