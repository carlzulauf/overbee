# One of a model server's models. Named so as not to clash with RubyLLM's
# Model, or the Model its Rails generator makes. Only enabled models that the
# server still has go in the chat's model picker.
class LlmModel < ApplicationRecord
  # What a client needs to talk to the model: an OpenAI-compatible base URL,
  # its key if any, and the model's id there
  Endpoint = Data.define(:base_url, :api_key, :model_id, :kind)

  belongs_to :model_server
  # A chat keeps its model's name, and needs another picked to go on
  has_many :chats, dependent: :nullify

  validates :model_id, presence: true, uniqueness: { scope: :model_server_id }
  validates :context_length_override, numericality: { only_integer: true, greater_than: 0, allow_nil: true }

  scope :pickable, -> { where(enabled: true, missing: false).joins(:model_server).includes(:model_server).order("model_servers.name", :model_id) }

  # The picker's choices, as { server => [models] }, servers by name
  def self.picker_groups
    pickable.group_by(&:model_server)
  end

  # A token count as people write it: 262144 is 256k, 200000 200k
  def self.short_tokens(count)
    if count >= 1.megabyte && (count % 1.megabyte).zero? then "#{count / 1.megabyte}M"
    elsif count >= 1000 && (count % 1024).zero? then "#{count / 1024}k"
    elsif count >= 1000 then "#{(count / 1000.0).round}k"
    else count.to_s
    end
  end

  def pickable?
    enabled? && !missing?
  end

  # The length set by hand, or else the one the server gave, or nil
  def effective_context_length
    context_length_override || context_length
  end

  def display_name
    name.presence || model_id
  end

  def endpoint
    Endpoint.new(base_url: model_server.base_url, api_key: model_server.api_key, model_id: model_id, kind: model_server.kind)
  end
end
