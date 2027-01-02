Rails.application.routes.draw do
  get "up" => "rails/health#show", :as => :rails_health_check

  get "sign_in" => "sessions#new"
  # POST /auth/underbee is OmniAuth's, which sends the user to underbee
  get "auth/underbee/callback" => "sessions#create"
  get "auth/failure" => "sessions#failure"
  get "auth/status" => "sessions#status"
  delete "sign_out" => "sessions#destroy"

  root "machines#index"

  resource :emulator, only: :update
  resource :font, only: :update
  resource :theme, only: :update
  resource :theme_colors, only: :update
  resource :project_action, only: :update
  resource :keybindings, only: :update
  # Skills, extensions and tools turned on or off for rbbot's chats
  resource :context_toggles, only: :update
  resource :lint_mode, only: :update
  # The address public share links start with (Setting.public_url)
  resource :public_url, only: :update
  resource :agent_limit, only: :update
  # The desktop app's tab strip (desktop/)
  get "desktop/tabs" => "desktop#tabs", :as => :desktop_tabs
  get "desktop/signed_out" => "desktop#signed_out", :as => :desktop_signed_out
  get "desktop/downloads" => "desktop#downloads", :as => :desktop_downloads
  get "stats" => "stats#show"
  # Every project's attachments and chats, searched at once
  get "search" => "searches#show"
  get "settings" => "settings#show"
  # Deploys main's latest (DeploysController)
  resource :deploy, only: :create
  # What a new chat's model is given, as rbbot --system-prompt shows it
  get "settings/context" => "context_previews#show", :as => :context_preview
  # The domains whose media the chat loads without asking
  resources :trusted_media_hosts, path: "settings/trusted-media", only: [:create, :destroy], constraints: {id: /\d+/}
  # The web_search tool's providers, SearXNG's URL and Brave's key, saved,
  # removed and tried, and which searches first (see WebSearch)
  patch "settings/web-search/default" => "web_search_settings#default", :as => :web_search_default
  post "settings/web-search/test" => "web_search_settings#test", :as => :web_search_test
  put "settings/web-search/:kind" => "web_search_settings#update", :as => :search_provider, :constraints => {kind: /searxng|brave/}
  delete "settings/web-search/:kind" => "web_search_settings#destroy", :constraints => {kind: /searxng|brave/}
  # How overbee works, for developers
  get "architecture" => "architecture#show"
  # Galleries of daisyUI styles, for picking from, and toasts to try out,
  # without doing anything real
  resources :previews, only: :index do
    collection do
      get :buttons
      get :icons
      get :inputs
      get :notifications
      post :notifications, action: :notify
    end
  end
  # Their old addresses, for bookmarks
  get "preview/:page" => redirect("/previews/%{page}"), :constraints => {page: /buttons|inputs|notifications/}

  # An upload shared publicly (AttachmentShare): its page, and its file, to
  # anyone with the link, signed in or not
  scope "s/:slug", controller: :shared_attachments, constraints: {slug: /[A-Za-z0-9_-]+/}, format: false do
    get "/", action: :show, as: :shared_attachment
    get "file", action: :file, as: :shared_attachment_file
    get "download", action: :download, as: :download_shared_attachment
  end

  # GitHub's webhook: a push to main has overbee say it's behind (DeployStatus)
  post "webhooks/github" => "github_webhooks#create", :as => :github_webhook

  # the host comes from the form, whose CSRF token is tied to this one path
  post "sessions" => "terminals#create", :as => :sessions

  post "hosts" => "hosts#create", :as => :hosts

  # The rbbot CLI's sign-ins: the CLI starts a login and polls for its
  # token, and I approve it, at its code
  scope "cli" do
    resources :logins, only: [:create, :show], param: :code, controller: "cli_logins", as: :cli_logins,
      constraints: {code: /[A-Za-z]{4}-[A-Za-z]{4}/} do
      post :approve, on: :member
      post :token, on: :collection
    end
    resources :tokens, only: [:destroy], controller: "cli_tokens", as: :cli_tokens
  end

  # The rbbot CLI's API (see Api::BaseController), chats by their slugs
  namespace :api, defaults: {format: :json} do
    get "/" => "info#show", :as => :info
    delete "token" => "tokens#destroy"
    get "models" => "models#index"
    get "project" => "projects#show"
    # A file attached from the CLI, before there's a chat; then, the chat's
    post "project/attachments" => "attachments#create", :as => :project_attachments
    get "system_prompt" => "system_prompts#show"
    # A chat sent from another overbee (see ChatTransfer)
    post "chat_imports" => "chat_imports#create"
    # bin/deploy_from_chat's message to its chat, once its deploy's done
    post "chat_wakes" => "chat_wakes#create"
    resources :chats, only: [:index, :create, :show, :update], param: :slug, constraints: {slug: /[a-z0-9][a-z0-9.-]*/} do
      post :stop, on: :member
      # The chat's Ruby process's REPL, a WebSocket, for the CLI's /pry
      resource :repl, only: :show
      resources :messages, only: :create
      resources :attachments, only: :create
      resources :queued_messages, only: :destroy, constraints: {id: /\d+/}
      resources :tool_calls, only: [], constraints: {id: /\d+/} do
        member do
          post :approve
          post :reject
        end
      end
    end
  end

  # Model servers, and their models picked for rbbot's chats
  scope "models" do
    get "/" => "model_servers#index", :as => :models
    # The default model, and the summarizer
    patch "roles" => "model_roles#update", :as => :model_roles
    resources :model_servers, path: "servers", only: [:show, :create, :update, :destroy] do
      post :refresh, on: :member
      # OpenRouter's catalog, for its page to filter, and the models configured from it
      get :catalog, on: :member
      post "models" => "llm_models#create", :as => :llm_models
    end
    patch ":id" => "llm_models#update", :as => :llm_model, :constraints => {id: /\d+/}
    delete ":id" => "llm_models#destroy", :constraints => {id: /\d+/}
  end

  # MCP servers whose tools rbbot's chats can have (see Connector): signing
  # in, with the address the browser lands on pasted back, and each tool's
  # policy
  resources :connectors, only: [:index, :show, :create, :update, :destroy], constraints: {id: /\d+/} do
    member do
      post :refresh
      post :sign_in
      post :finish_sign_in
      delete :sign_out
      patch :policies
    end
  end

  # tmux session names can hold anything but : and ., and a project is keyed
  # by its tproj name or its session's
  scope "hosts/:host_name", constraints: {host_name: /[^\/]+/, name: /[^\/]+/, key: /[^\/]+/}, format: false do
    get "/" => "machines#show", :as => :host
    patch "/" => "hosts#update"
    delete "/" => "hosts#destroy"
    # Up or down a place on the dashboard
    patch "move" => "hosts#move", :as => :move_host
    get "sessions/:name" => "terminals#show", :as => :host_session
    delete "sessions/:name" => "terminals#destroy"
    get "sessions/:name/socket" => "terminals#socket", :as => :host_session_socket
    get "sessions/:name/capture" => "terminals#capture", :as => :host_session_capture
    get "sessions/:name/detached" => "terminals#detached", :as => :host_session_detached
    # The project's page, its default tool
    get "projects/:key" => "projects#show", :as => :host_project
    # The new chat and terminal pages' old addresses, for bookmarks and saved tabs
    get "projects/:key/rbbot" => redirect("/hosts/%{host_name}/projects/%{key}/chats/new")
    get "projects/:key/terminal" => redirect("/hosts/%{host_name}/projects/%{key}/terminal/new")
    get "projects/:key/editor" => "editors#show", :as => :host_project_editor
    # rbbot's chats in the project
    scope "projects/:key", as: :host_project do
      # Its terminal: starts the project's tmux session, then goes to it
      resource :terminal, only: :new
      # Files dropped on the project's landing page, ten at a time
      resources :uploads, only: [:index, :create, :show, :destroy], constraints: {id: /\d+/} do
        get :download, on: :member
      end
      # An upload's own page, which View opens: the project's header, and the
      # file played, shown or offered to download
      resources :attachments, only: :show, constraints: {id: /\d+/} do
        # Sharing it publicly, at /s/:slug, and its slug, and the Files
        # widget's Share popover's form for it
        resource :share, only: [:show, :update], controller: "attachment_shares"
      end
      # The widgets on its page (see Widgets): added from its cog menu, set,
      # moved and taken off, a lazy one's frame, and a Show file widget's file
      resources :widgets, controller: :project_widgets, only: [:show, :create, :update, :destroy], constraints: {id: /\d+/} do
        member do
          patch :move
          get :file
        end
      end
      # Videos downloaded from links by its Download video widget, taken off
      # its list, and a failed one given to rbbot
      resources :video_downloads, only: [:create, :destroy], constraints: {id: /\d+/} do
        post :ask_rbbot, on: :member
      end
      # Its resident Ruby processes: a chat's (chat-29), or its own
      # (project-7), with a REPL page and its socket
      resources :ruby_processes, path: "ruby", only: [:show, :create, :destroy], param: :name,
        constraints: {name: /(chat|project)-\d+/} do
        get :socket, on: :member
      end
      # What's typed in the new chat page's message input, saved unsent
      resource :new_chat_input, path: "chats/new/input", only: :update, controller: "chat_inputs"
      # An exported chat's file, imported from the new chat page
      resources :chat_imports, path: "chats/import", only: :create
      resources :chats, only: [:index, :new, :create, :show, :update], constraints: {id: /\d+/} do
        member do
          post :stop
          # A draft (see Chat): started, or copied to a new chat that's started
          post :start
          post :start_new
          post :archive
          post :unarchive
          patch :slug
          patch :title
          post :retitle
          get :slug_check
          # The chat as a file, to import into another overbee (see ChatTransfer)
          get :export
        end
        resources :messages, only: [:index, :create]
        # What's typed in its message input, saved unsent
        resource :input, only: :update, controller: "chat_inputs"
        # Sending it to another machine's overbee (see ChatDestination)
        resources :sends, only: [:index, :create], controller: "chat_sends"
        resources :compactions, only: [:create, :show], constraints: {id: /\d+/}
        resources :queued_messages, only: :destroy, constraints: {id: /\d+/}
        # The wait the model's set (see ChatWait), woken now or cancelled
        resources :waits, only: :destroy, controller: "chat_waits", constraints: {id: /\d+/} do
          post :wake, on: :member
        end
        resources :tool_calls, only: [], constraints: {id: /\d+/} do
          member do
            post :approve
            post :reject
          end
        end
      end
    end
    post "editor" => "editors#start", :as => :host_editor
    delete "editor" => "editors#stop"
  end

  # Everything the editor asks its server for, which it takes as its own root
  match "editors/:host_name(/*path)" => "editors#proxy", :via => :all, :format => false,
    :constraints => {host_name: /[^\/]+/, path: /.*/}, :as => :editor_proxy
end
