# An app-wide preference, by key, with its value as JSON. Only what's been
# set is kept, so a preference that hasn't is its default.
class Setting < ApplicationRecord
  validates :key, presence: true, uniqueness: true

  def self.get(key, default = nil)
    record = find_by(key: key.to_s)
    record ? record.value : default
  end

  def self.set(key, value)
    find_or_initialize_by(key: key.to_s).update!(value:)
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  # How every model's scripts are linted, but for a model with its own
  # (see LlmModel#effective_lint_mode)
  def self.lint_mode = Rbbot::LintMode.pick(get(:lint_mode))

  def self.lint_mode=(mode)
    raise ArgumentError, "unknown lint mode #{mode.inspect}" unless Rbbot::LintMode.valid?(mode)
    set(:lint_mode, mode)
  end
end
