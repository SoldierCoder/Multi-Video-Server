defmodule VideoServerWeb.Api.AccountController do
  @moduledoc "Tenant sign-up, login, and tenant user management."
  use VideoServerWeb, :controller

  alias VideoServer.{Accounts, Tenants}
  alias VideoServerWeb.Api.JSON, as: J

  action_fallback VideoServerWeb.Api.FallbackController

  # POST /api/tenants  {name, slug, admin_email, admin_password}
  def create_tenant(conn, params) do
    with {:ok, %{tenant: tenant, admin: admin}} <- Tenants.create_tenant_with_admin(params) do
      conn
      |> put_status(:created)
      |> json(%{
        tenant: J.tenant(tenant),
        user: J.user(admin),
        token: Accounts.generate_api_token(admin)
      })
    end
  end

  # POST /api/session  {tenant, email, password}
  def login(conn, params) do
    with {:ok, user} <-
           Accounts.authenticate(params["tenant"], params["email"], params["password"]) do
      json(conn, %{
        token: Accounts.generate_api_token(user),
        user: J.user(user),
        tenant: J.tenant(user.tenant)
      })
    end
  end

  # GET /api/me
  def me(conn, _params) do
    scope = conn.assigns.current_scope
    json(conn, %{user: J.user(scope.user), tenant: J.tenant(scope.tenant)})
  end

  # GET /api/users  (admin)
  def list_users(conn, _params) do
    scope = conn.assigns.current_scope

    if VideoServer.Accounts.Scope.admin?(scope) do
      json(conn, %{data: Enum.map(Accounts.list_users(scope), &J.user/1)})
    else
      {:error, :forbidden}
    end
  end

  # POST /api/users  {email, password, role}  (admin)
  def create_user(conn, params) do
    with {:ok, user} <-
           Accounts.create_user(
             conn.assigns.current_scope,
             Map.take(params, ~w(email password role))
           ) do
      conn |> put_status(:created) |> json(%{data: J.user(user)})
    end
  end
end
