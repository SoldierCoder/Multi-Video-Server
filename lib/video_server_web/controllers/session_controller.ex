defmodule VideoServerWeb.SessionController do
  use VideoServerWeb, :controller

  alias VideoServer.Accounts
  alias VideoServerWeb.UserAuth

  def new(conn, _params) do
    render(conn, :new, form: Phoenix.Component.to_form(%{}, as: :user))
  end

  def create(conn, %{"user" => %{"tenant" => tenant, "email" => email, "password" => pw} = params}) do
    case Accounts.authenticate(tenant, email, pw) do
      {:ok, user} ->
        UserAuth.log_in(conn, user)

      {:error, _} ->
        conn
        |> put_flash(:error, "Invalid tenant, email or password.")
        |> render(:new,
          form: Phoenix.Component.to_form(Map.delete(params, "password"), as: :user)
        )
    end
  end

  def delete(conn, _params), do: UserAuth.log_out(conn)
end
