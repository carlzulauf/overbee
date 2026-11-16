# A provider in an OpenRouter server's catalog, with where it's based
class CatalogProvider < ApplicationRecord
  belongs_to :model_server
end
