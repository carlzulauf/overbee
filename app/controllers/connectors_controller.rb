# The Connectors page: MCP servers on the left, the chosen one's sign-in and
# tools on the right, laid out as the Models page is (see Connector).
# Adding one connects and lists its tools; one that wants signing in is
# saved all the same, to be signed in from its page. Sign in sends the
# browser to the server's authorization page, and the address it's
# redirected to afterwards, which nothing answers, is pasted back to finish.
class ConnectorsController < ApplicationController
  before_action :find_connector, except: [:index, :create]

  def index
    @connector = Connector.ordered.first
    render_page
  end

  def show
    render_page
  end

  def create
    @new_connector = Connector.new(connector_params)
    if @new_connector.save
      log_activity("add connector", connector: @new_connector.name, url: @new_connector.url)
      @new_connector.refresh
      redirect_to @new_connector, **added_flash(@new_connector), status: :see_other
    else
      @connector = Connector.ordered.first
      flash.now[:alert] = "Couldn't add #{@new_connector.name.presence || "a connector"}: #{@new_connector.errors.full_messages.to_sentence}"
      render_page status: :unprocessable_content
    end
  end

  def update
    # A blank header value keeps the one saved, which is never shown again
    attributes = connector_params
    attributes.delete(:header_value) if attributes[:header_value].blank?
    if @connector.update(attributes)
      log_activity("update connector", connector: @connector.name, url: @connector.url)
      redirect_to @connector, notice: "Saved #{@connector.name}", status: :see_other
    else
      @editing = true
      flash.now[:alert] = "Couldn't save #{@connector.name_was}: #{@connector.errors.full_messages.to_sentence}"
      @connector.restore_attributes(%i[header_value])
      render_page status: :unprocessable_content
    end
  end

  def refresh
    if @connector.refresh
      redirect_to @connector, notice: "Refreshed #{@connector.name}: #{helpers.pluralize(@connector.tool_list.count { !it["missing"] }, "tool")}", status: :see_other
    else
      redirect_to @connector, alert: "Couldn't refresh #{@connector.name}: #{@connector.error}", status: :see_other
    end
  end

  # Sends the browser to the server's authorization page
  def sign_in
    return head(:not_found) unless @connector.oauth?
    url = @connector.sign_in_url
    log_activity("sign in to connector", connector: @connector.name)
    redirect_to url, allow_other_host: true, status: :see_other
  rescue Connector::OauthStorage::Error => e
    redirect_to @connector, alert: e.message, status: :see_other
  end

  # The address the browser was sent to after signing in, pasted
  def finish_sign_in
    return head(:not_found) unless @connector.oauth?
    if @connector.finish_sign_in!(params[:callback_url])
      log_activity("signed in to connector", connector: @connector.name)
      redirect_to @connector, notice: "Signed in to #{@connector.name}, which has #{helpers.pluralize(@connector.tool_list.size, "tool")}", status: :see_other
    else
      redirect_to @connector, alert: "Signed in, but couldn't list #{@connector.name}'s tools: #{@connector.error}", status: :see_other
    end
  rescue Connector::OauthStorage::Error => e
    redirect_to @connector, alert: e.message, status: :see_other
  end

  def sign_out
    @connector.sign_out!
    log_activity("sign out of connector", connector: @connector.name)
    redirect_to @connector, notice: "Signed out of #{@connector.name}", status: :see_other
  end

  # A tool's policy, or every read-only tool's at once
  def policies
    if (policy = params[:reads].presence_in(Connector::POLICIES))
      @connector.set_read_policies!(policy)
    else
      @connector.set_policies!(params.fetch(:policies, {}).permit!.to_h)
    end
    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.replace(helpers.dom_id(@connector, :tools), partial: "connectors/tools", locals: {connector: @connector}) }
      format.html { redirect_to @connector, status: :see_other }
    end
  end

  def destroy
    @connector.destroy!
    log_activity("delete connector", connector: @connector.name)
    redirect_to connectors_url, notice: "Deleted #{@connector.name}", status: :see_other
  end

  private

  def find_connector
    @connector = Connector.find_by(id: params[:id]) or head(:not_found)
  end

  def connector_params
    params.expect(connector: [:name, :url, :auth, :header_name, :header_value])
  end

  def added_flash(connector)
    if connector.connected?
      {notice: "Added #{connector.name}, with #{helpers.pluralize(connector.tool_list.size, "tool")}, all off"}
    elsif connector.needs_sign_in?
      {notice: "Added #{connector.name}. Sign in to list its tools."}
    else
      {alert: "Added #{connector.name}, but couldn't connect: #{connector.error}"}
    end
  end

  def render_page(status: :ok)
    @connectors = Connector.ordered
    render :index, status: status
  end
end
