require "rails_helper"
require "middleware/loopback_only"

# Development and native have no sign in (Overbee.open?); production and
# test do
RSpec.describe "signing in, by environment", type: :request do
  def in_env(name)
    allow(Rails).to receive(:env).and_return(ActiveSupport::EnvironmentInquirer.new(name))
  end

  before { allow_any_instance_of(Tmux).to receive(:exists?).and_return(true) }

  %w[development native].each do |name|
    context "in #{name}" do
      before { in_env(name) }

      it "signs every browser in as the local user" do
        get "/settings"
        expect(response).to have_http_status(:ok)
        expect(User.sole).to have_attributes(sub: "development", role: "admin")
        get "/settings"
        expect(User.count).to eq(1)
      end

      it "takes the rbbot CLI without a token, and tells it so" do
        get "/api"
        expect(response.parsed_body).to include("sign_in" => false)
        get "/api/models"
        expect(response).to have_http_status(:ok)
        delete "/api/token"
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  %w[production test].each do |name|
    context "in #{name}" do
      before { in_env(name) }

      it "sends a browser to sign in" do
        get "/settings"
        expect(response).to redirect_to(sign_in_url)
        expect(User.count).to eq(0)
      end

      it "turns the rbbot CLI away without a token, and tells it to sign in" do
        get "/api"
        expect(response.parsed_body).to include("sign_in" => true)
        get "/api/models"
        expect(response).to have_http_status(:unauthorized)
        expect(response.parsed_body["error"]).to include("rbbot --login")
      end
    end
  end
end

RSpec.describe Middleware::LoopbackOnly do
  let(:app) { described_class.new(->(_env) { [200, {}, ["ok"]] }) }

  it "answers this machine, straight" do
    expect(app.call("REMOTE_ADDR" => "127.0.0.1").first).to eq(200)
    expect(app.call("REMOTE_ADDR" => "::1").first).to eq(200)
  end

  it "turns away anything else, or anything through a proxy" do
    expect(app.call("REMOTE_ADDR" => "100.64.0.7").first).to eq(403)
    expect(app.call("REMOTE_ADDR" => "").first).to eq(403)
    expect(app.call("REMOTE_ADDR" => "127.0.0.1", "HTTP_X_FORWARDED_FOR" => "203.0.113.9").first).to eq(403)
    expect(app.call("REMOTE_ADDR" => "127.0.0.1", "HTTP_FORWARDED" => "for=203.0.113.9").first).to eq(403)
  end
end
