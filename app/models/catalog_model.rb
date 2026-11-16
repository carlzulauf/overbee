# A model in an OpenRouter server's catalog, at OpenRouter's own price for it.
# Prices are in dollars per million tokens.
class CatalogModel < ApplicationRecord
  belongs_to :model_server
end
