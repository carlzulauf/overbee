# The Models page: model servers on the left, the chosen one's models on the
# right. Adding a server, or changing its URL or key, asks it for its models,
# and it isn't saved unless it answers. An OpenRouter server's catalog is
# fetched in a job, and given to its page as JSON to filter. A Claude server
# isn't saved unless claude is signed in there, and its Refresh asks again.
class ModelServersController < ApplicationController
  before_action :find_server, except: [:index, :create]

  def index
    @server = ModelServer.ordered.first
    render_page
  end

  def show
    render_page
  end

  def create
    @new_server = ModelServer.new(server_params)
    # OpenRouter's form asks only for the key
    @new_server.name = ModelServer.unused_name("OpenRouter") if @new_server.openrouter? && @new_server.name.blank?
    if @new_server.save
      log_activity("add model server", server: @new_server.name, address: @new_server.address)
      notice = if @new_server.openrouter? then "Added #{@new_server.name}. Fetching its catalog of models and providers…"
      else "Added #{@new_server.name}, with #{helpers.pluralize(@new_server.llm_models.size, "model")}, all disabled"
      end
      redirect_to @new_server, notice: notice, status: :see_other
    else
      @server = ModelServer.ordered.first
      flash.now[:alert] = "Couldn't add #{@new_server.name.presence || "a server"}: #{@new_server.errors.full_messages.to_sentence}"
      render_page status: :unprocessable_content
    end
  end

  def update
    # A blank key keeps the one saved, which is never shown again
    attributes = server_params
    attributes.delete(:api_key) if attributes[:api_key].blank? && params.dig(:model_server, :clear_api_key) != "1"
    if @server.update(attributes)
      log_activity("update model server", server: @server.name, address: @server.address)
      redirect_to @server, notice: "Saved #{@server.name}", status: :see_other
    else
      @editing = true
      flash.now[:alert] = "Couldn't save #{@server.name_was}: #{@server.errors.full_messages.to_sentence}"
      @server.restore_attributes(%i(api_key))
      render_page status: :unprocessable_content
    end
  end

  def refresh
    if @server.openrouter?
      @server.refresh_later
      redirect_to @server, notice: "Fetching #{@server.name}'s catalog…", status: :see_other
    elsif @server.refresh
      redirect_to @server, notice: "Refreshed #{@server.name}", status: :see_other
    else
      redirect_to @server, alert: "Couldn't refresh #{@server.name}: #{@server.errors.full_messages.to_sentence}", status: :see_other
    end
  end

  # The catalog, compactly, for the page's openrouter controller to filter
  def catalog
    return head(:not_found) unless @server.openrouter?
    expires_now
    render json: @server.catalog_data if stale?(etag: [@server.refreshed_at, @server.catalog_models.count], last_modified: @server.refreshed_at)
  end

  def destroy
    @server.destroy!
    log_activity("delete model server", server: @server.name)
    redirect_to models_url, notice: "Deleted #{@server.name}", status: :see_other
  end

  private

  def find_server
    @server = ModelServer.find_by(id: params[:id]) or head(:not_found)
  end

  def server_params
    params.expect(model_server: [:name, :base_url, :kind, :api_key, :config_dir])
  end

  def render_page(status: :ok)
    @servers = ModelServer.ordered.includes(:llm_models)
    render :index, status: status
  end
end
