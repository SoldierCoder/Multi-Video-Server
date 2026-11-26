defmodule VideoServerWeb.PageController do
  use VideoServerWeb, :controller

  def home(conn, _params) do
    if conn.assigns.current_scope,
      do: redirect(conn, to: ~p"/movies"),
      else: redirect(conn, to: ~p"/login")
  end
end
