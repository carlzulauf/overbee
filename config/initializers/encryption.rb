# Underbee's tokens are encrypted at rest. The keys derive from secret_key_base,
# so there's one secret to look after rather than four.
Rails.application.config.after_initialize do
  generator = Rails.application.key_generator
  ActiveRecord::Encryption.configure(
    primary_key: generator.generate_key("overbee/tokens/primary", 32).unpack1("H*"),
    deterministic_key: generator.generate_key("overbee/tokens/deterministic", 32).unpack1("H*"),
    key_derivation_salt: generator.generate_key("overbee/tokens/salt", 32).unpack1("H*"),
  )
end
