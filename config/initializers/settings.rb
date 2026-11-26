# Overbee's URLs and hosts, and underbee's settings, with its client id and
# secret. assets:precompile boots without the key, so it skips them.
OVERBEE = Rails.application.config_for(:overbee)
UNDERBEE = Rails.application.config_for(:underbee)

if Overbee.open?
  UNDERBEE[:client_id] = ENV["UNDERBEE_CLIENT_ID"]
  UNDERBEE[:client_secret] = ENV["UNDERBEE_CLIENT_SECRET"]
elsif !ENV["SECRET_KEY_BASE_DUMMY"]
  UNDERBEE.merge!(Rails.application.credentials.underbee || {})
end
