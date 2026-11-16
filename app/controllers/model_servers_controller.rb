# The Models page: model servers on the left, the chosen one's models on the
# right. Adding a server, or changing its URL or key, asks it for its models,
# and it isn't saved unless it answers.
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
    if @new_server.save
      log_activity("add model server", server: @new_server.name, url: @new_server.base_url)
      redirect_to @new_server, notice: "Added #{@new_server.name}, with #{helpers.pluralize(@new_server.llm_models.size, "model")}, all disabled", status: :see_other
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
      log_activity("update model server", server: @server.name, url: @server.base_url)
      redirect_to @server, notice: "Saved #{@server.name}", status: :see_other
    else
      @editing = true
      flash.now[:alert] = "Couldn't save #{@server.name_was}: #{@server.errors.full_messages.to_sentence}"
      @server.restore_attributes(%i(api_key))
      render_page status: :unprocessable_content
    end
  end

  def refresh
    if @server.refresh
      redirect_to @server, notice: "Refreshed #{@server.name}", status: :see_other
    else
      redirect_to @server, alert: "Couldn't refresh #{@server.name}: #{@server.errors.full_messages.to_sentence}", status: :see_other
    end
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
    params.expect(model_server: [:name, :base_url, :kind, :api_key])
  end

  def render_page(status: :ok)
    @servers = ModelServer.ordered.includes(:llm_models)
    render :index, status: status
  end
end
