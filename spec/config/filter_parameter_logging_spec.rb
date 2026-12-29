require "rails_helper"

RSpec.describe "Filtered parameters" do
  let(:filter) { ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters) }

  it "keeps credentials out of the log" do
    params = {
      "connector" => {"header_value" => "Bearer sk-123"},
      "callback_url" => "http://localhost/callback?code=abc&state=xyz",
      "code" => "ABCD-1234",
      "model_server" => {"api_key" => "sk-456"}
    }

    expect(filter.filter(params)).to eq(
      "connector" => {"header_value" => "[FILTERED]"},
      "callback_url" => "[FILTERED]",
      "code" => "[FILTERED]",
      "model_server" => {"api_key" => "[FILTERED]"}
    )
  end

  it "leaves names that only contain a filtered word" do
    params = {"header_name" => "Authorization", "auto_compact" => "1", "key" => "overbee", "content" => "hi"}

    expect(filter.filter(params)).to eq(params)
  end
end
