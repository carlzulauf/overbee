# Staging runs as production does, but in a container (Dockerfile) on a
# server of its own, such as an abridge staging VM, rather than as nax's
# user service. Its URL and its underbee come from the environment rather
# than credentials, so it needs no key:
#
#   OVERBEE_URL          http://overbee.192.168.1.95.sslip.io
#   SECRET_KEY_BASE
#   UNDERBEE_ISSUER, UNDERBEE_CLIENT_ID, UNDERBEE_CLIENT_SECRET
#
# It has no systemd to scope tmux servers with, and pushes to GitHub don't
# deploy it (config/overbee.yml).
require_relative "production"

Rails.application.configure do
  config.hosts = [URI(ENV.fetch("OVERBEE_URL")).host]
end
