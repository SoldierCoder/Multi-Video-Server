defmodule VideoServerWeb.Router do
  use VideoServerWeb, :router

  import VideoServerWeb.UserAuth, only: [fetch_current_scope: 2, require_api_user: 2]

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {VideoServerWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :api_auth do
    plug :require_api_user
  end

  # HLS playback: authorised by the signed token in the path, no cookies or headers.
  scope "/stream", VideoServerWeb do
    get "/:token/*path", StreamController, :show
  end

  scope "/api", VideoServerWeb.Api do
    pipe_through :api

    post "/tenants", AccountController, :create_tenant
    post "/session", AccountController, :login
  end

  scope "/api", VideoServerWeb.Api do
    pipe_through [:api, :api_auth]

    get "/me", AccountController, :me
    get "/users", AccountController, :list_users
    post "/users", AccountController, :create_user

    resources "/movies", MovieController, except: [:new, :edit]
    get "/movies/:id/playback", MovieController, :playback
  end

  scope "/", VideoServerWeb do
    pipe_through :browser

    get "/", PageController, :home
    get "/login", SessionController, :new
    post "/login", SessionController, :create
    delete "/logout", SessionController, :delete

    live_session :authenticated, on_mount: [{VideoServerWeb.UserAuth, :require_authenticated}] do
      live "/movies", MovieLive.Index, :index
      live "/movies/:id", MovieLive.Show, :show
    end
  end
end
