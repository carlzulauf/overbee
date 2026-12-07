# Adding a machine, disabling or enabling it, moving it up or down the
# dashboard, and deleting it
class HostsController < ApplicationController
  before_action :find_host, except: :create

  def create
    host = Host.new(params.expect(host: [:name, :ssh]))
    if host.save
      log_activity("add host", host: host.name, ssh: host.ssh)
      redirect_to root_url, notice: "Added #{host.name}", status: :see_other
    else
      redirect_to root_url, alert: "Couldn't add #{host.name.presence || "a machine"}: #{host.errors.full_messages.to_sentence}", status: :see_other
    end
  end

  def update
    @host.update!(enabled: params[:enabled] == "true")
    log_activity(@host.enabled? ? "enable host" : "disable host", host: @host.name)
    redirect_to root_url, notice: "#{@host.enabled? ? "Enabled" : "Disabled"} #{@host.name}", status: :see_other
  end

  def move
    @host.move!((params[:direction] == "up") ? -1 : 1)
    redirect_to root_url, status: :see_other
  end

  def destroy
    @host.destroy!
    log_activity("delete host", host: @host.name)
    redirect_to root_url, notice: "Deleted #{@host.name}", status: :see_other
  end

  private

  def find_host
    @host = Host.find_by(name: params[:host_name]) or head(:not_found)
  end
end
