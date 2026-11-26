require "rails_helper"

RSpec.describe ApplicationCable::Connection, type: :channel do
  let(:user) { User.create!(sub: "user-1", name: "Carl", role: "admin") }
  let(:session) { user.sessions.create!(access_token: "access", refresh_token: "refresh", expires_at: 1.hour.from_now, checked_at: Time.current) }
  let(:same_origin) { {"Origin" => "http://overbee.test", "Host" => "overbee.test"} }

  it "identifies the signed-in user" do
    cookies.signed[ApplicationController::SESSION_COOKIE] = session.id
    connect "/cable", headers: same_origin
    expect(connection.current_user).to eq(user)
  end

  it "rejects a browser that isn't signed in" do
    expect { connect "/cable", headers: same_origin }.to have_rejected_connection
  end

  it "rejects a session that's been ended" do
    cookies.signed[ApplicationController::SESSION_COOKIE] = session.id
    session.destroy
    expect { connect "/cable", headers: same_origin }.to have_rejected_connection
  end

  it "rejects another site's page, even with the cookie" do
    cookies.signed[ApplicationController::SESSION_COOKIE] = session.id
    expect { connect "/cable", headers: {"Origin" => "http://other.test", "Host" => "overbee.test"} }.to have_rejected_connection
  end

  it "takes the rbbot CLI with no token as the local user where there's no sign in, and only there" do
    expect { connect "/cable" }.to have_rejected_connection
    allow(Rails).to receive(:env).and_return(ActiveSupport::EnvironmentInquirer.new("native"))
    connect "/cable"
    expect(connection.current_user).to have_attributes(sub: "development")
    expect { connect "/cable", headers: {"Origin" => "http://other.test", "Host" => "overbee.test"} }.to have_rejected_connection
  end

  describe "the rbbot CLI's" do
    it "identifies the user by a bearer token, from anywhere, and notes its use" do
      record, token = CliToken.issue!(user, "frix")
      connect "/cable", headers: { "Authorization" => "Bearer #{token}" }
      expect(connection.current_user).to eq(user)
      expect(record.reload.last_used_at).to be_present
    end

    it "rejects a token that's unknown, or revoked" do
      record, token = CliToken.issue!(user, "frix")
      record.destroy
      expect { connect "/cable", headers: { "Authorization" => "Bearer #{token}" } }.to have_rejected_connection
      expect { connect "/cable", headers: { "Authorization" => "Bearer nope" }.merge(same_origin) }.to have_rejected_connection
    end
  end
end
