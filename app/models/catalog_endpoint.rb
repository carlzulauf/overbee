# One provider's offer of a model in an OpenRouter server's catalog: its
# price, context length, and whether it takes tools and keeps no data
class CatalogEndpoint < ApplicationRecord
  belongs_to :model_server
end
