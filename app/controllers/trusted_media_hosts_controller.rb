# The domains whose media the chat loads by itself (see TrustedMediaHost),
# added and removed in Settings
class TrustedMediaHostsController < ApplicationController
  def create
    host = TrustedMediaHost.new(domain: params[:domain])
    if host.save
      redirect_to settings_path(anchor: "trusted-media"), notice: "Media from #{host.domain} loads by itself.", status: :see_other
    else
      redirect_to settings_path(anchor: "trusted-media"), alert: host.errors.full_messages.to_sentence, status: :see_other
    end
  end

  def destroy
    host = TrustedMediaHost.find(params[:id])
    host.destroy
    redirect_to settings_path(anchor: "trusted-media"), notice: "Media from #{host.domain} waits for a click.", status: :see_other
  end
end
