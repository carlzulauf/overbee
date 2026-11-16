# Fetches an OpenRouter server's catalog, which takes a request per model,
# out of the request that asked for it (see ModelServer#refresh_catalog)
class ModelCatalogJob < ApplicationJob
  def perform(server_id)
    ModelServer.find_by(id: server_id)&.refresh_catalog
  end
end
