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
end
