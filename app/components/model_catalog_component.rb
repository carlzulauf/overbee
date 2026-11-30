# An OpenRouter server's catalog, to configure models from: Allowed Providers
# and Allowed Models side by side, each with filters, and Add below. The
# catalog's fetched as JSON by the openrouter-catalog controller, which does
# the filtering, so choosing a provider narrows the models at once.
class ModelCatalogComponent < ApplicationComponent
  CONTEXT_CHOICES = [["Any context", 0], ["32k+", 32_768], ["64k+", 65_536], ["128k+", 131_072], ["200k+", 200_000], ["256k+", 262_144], ["1M+", 1_000_000]]

  def initialize(server:)
    @server = server
  end
end
