defmodule VideoServerWeb.UserAuth do
  @moduledoc """
  Resolves the caller into a `Scope` (user + tenant).

    * API requests: `Authorization: Bearer <token>` from `POST /api/session`.
    * Browser requests: `user_id` in the signed session cookie.
  """
  use VideoServerWeb, :verified_routes

  import Plug.Conn
  import Phoenix.Controller

  alias VideoServer.Accounts
  alias VideoServer.Accounts.Scope

  ## API

  def require_api_user(conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, user} <- Accounts.verify_api_token(String.trim(token)) do
      assign(conn, :current_scope, Scope.for_user(user))
    else
      _ ->
        conn
        |> put_status(:unauthorized)
        |> json(%{error: "unauthorized"})
        |> halt()
    end
  end

  ## Browser

  def fetch_current_scope(conn, _opts) do
    user = if id = get_session(conn, :user_id), do: Accounts.get_user_with_tenant(id)
    assign(conn, :current_scope, Scope.for_user(user))
  end

  def log_in(conn, user) do
    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> put_session(:user_id, user.id)
    |> put_session(:live_socket_id, "users_sessions:#{user.id}")
    |> redirect(to: ~p"/movies")
  end

  def log_out(conn) do
    if live_socket_id = get_session(conn, :live_socket_id) do
      VideoServerWeb.Endpoint.broadcast(live_socket_id, "disconnect", %{})
    end

    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> redirect(to: ~p"/login")
  end

  def on_mount(:require_authenticated, _params, session, socket) do
    socket =
      Phoenix.Component.assign_new(socket, :current_scope, fn ->
        user = if id = session["user_id"], do: Accounts.get_user_with_tenant(id)
        Scope.for_user(user)
      end)

    if socket.assigns.current_scope do
      {:cont, socket}
    else
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(:error, "Please sign in.")
       |> Phoenix.LiveView.redirect(to: ~p"/login")}
    end
  end
end
