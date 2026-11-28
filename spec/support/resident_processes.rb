# Chats' ids come round again from one example to the next, so a
# resident Ruby process an example started (see Rbbot::Resident) is
# ended after it, rather than left for the next to find
RSpec.configure do |config|
  config.after do
    sockets = Dir.glob(File.join(Rbbot::Resident.local_directory, "*.sock"))
    sockets.each { |socket| Rbbot::Resident.shutdown(Host.new(name: "local"), File.basename(socket, ".sock")) }
  end
end
