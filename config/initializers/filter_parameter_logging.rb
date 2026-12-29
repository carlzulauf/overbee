# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  # A connector's auth header (an API key), the OAuth callback address with
  # its authorization code, and a CLI login's code. Only `code` itself, as
  # parts of other names are no secret
  :header_value, :callback_url, /\Acode\z/
]
