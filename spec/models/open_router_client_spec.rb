require "rails_helper"
require "support/model_server_stubs"

RSpec.describe OpenRouterClient do
  let(:client) { described_class.new(base_url: "https://openrouter.ai/api/v1/", api_key: "or-key") }

  before { stub_openrouter }

  it "checks the key" do
    expect(client.verify).to be(true)
    expect { described_class.new(base_url: "https://openrouter.ai/api/v1", api_key: "bad").verify }.to raise_error(WebMock::NetConnectNotAllowedError)
    stub_request(:get, "https://openrouter.ai/api/v1/key").with(headers: { "Authorization" => "Bearer bad" }).to_return(status: 401)
    expect { described_class.new(base_url: "https://openrouter.ai/api/v1", api_key: "bad").verify }
      .to raise_error(ModelServerClient::Error, "openrouter.ai rejected the API key")
  end

  it "fetches the providers, with where they're headquartered" do
    deepinfra = client.providers.find { |provider| provider.slug == "deepinfra" }
    expect(deepinfra).to have_attributes(name: "DeepInfra", headquarters: "US", datacenters: [])
  end

  it "fetches the models, with prices per million tokens and whether they take tools" do
    models = client.catalog_models.index_by(&:model_id)
    expect(models.keys).to contain_exactly("deepseek/deepseek-v3.2", "mistralai/mistral-nemo", "tencent/hy-mt2-7b")
    expect(models["deepseek/deepseek-v3.2"].to_h).to include(name: "DeepSeek: DeepSeek V3.2", context_length: 163840, supports_tools: true)
    expect(models["mistralai/mistral-nemo"]).to have_attributes(input_price: 0.029, output_price: 0.03)
    expect(models["tencent/hy-mt2-7b"].supports_tools).to be(false)
  end

  it "takes a model's endpoints together per provider, leaving out service tiers" do
    catalog = client.catalog
    nemo = catalog.endpoints.select { |endpoint| endpoint.model_id == "mistralai/mistral-nemo" }.index_by(&:provider_slug)

    expect(nemo.keys).to eq(%w(deepinfra dekallm io-net mistral parasail))
    # deepinfra/fp8/flex is a service tier, which "deepinfra" alone doesn't use
    expect(nemo["deepinfra"].to_h).to eq(model_id: "mistralai/mistral-nemo", provider_slug: "deepinfra", context_length: 131072,
      input_price: 0.029, output_price: 0.03, quantization: "fp8", supports_tools: true, zero_retention: true)
    expect(nemo["parasail"]).to have_attributes(supports_tools: false, zero_retention: true)
    deepseek = catalog.endpoints.select { |endpoint| endpoint.model_id == "deepseek/deepseek-v3.2" }.index_by(&:provider_slug)
    expect(deepseek.transform_values(&:zero_retention)).to eq(
      "atlas-cloud" => false, "baidu" => false, "deepinfra" => true, "digitalocean" => true, "gmicloud" => false, "siliconflow" => true,
    )
    expect(catalog.failures).to be_empty
  end

  it "says how far it's got, and counts a model whose endpoints couldn't be had" do
    stub_request(:get, "https://openrouter.ai/api/v1/models/tencent/hy-mt2-7b/endpoints").to_return(status: 502)
    progress = []
    catalog = client.catalog { |done, total| progress << [done, total] }

    expect(progress).to eq([[0, 3], [1, 3], [2, 3], [3, 3]])
    expect(catalog.failures).to eq(["tencent/hy-mt2-7b"])
    expect(catalog.endpoints.map(&:model_id).uniq).to eq(%w(deepseek/deepseek-v3.2 mistralai/mistral-nemo))
  end

  it "does without the zero retention list" do
    stub_request(:get, "https://openrouter.ai/api/v1/endpoints/zdr").to_return(status: 500)
    expect(client.catalog.endpoints.none?(&:zero_retention)).to be(true)
  end
end
