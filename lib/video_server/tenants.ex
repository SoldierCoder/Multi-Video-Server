defmodule VideoServer.Tenants do
  @moduledoc "Tenants are the isolation boundary: every user and movie belongs to exactly one."

  alias Ecto.Multi
  alias VideoServer.Repo
  alias VideoServer.Tenants.Tenant
  alias VideoServer.Accounts

  def get_tenant_by_slug(slug) when is_binary(slug),
    do: Repo.get_by(Tenant, slug: String.downcase(slug))

  @doc """
  Creates a tenant together with its first admin user.

  Expects `%{"name", "slug", "admin_email", "admin_password"}`.
  Returns `{:ok, %{tenant: tenant, admin: user}}` or `{:error, step, changeset, _}`.
  """
  def create_tenant_with_admin(attrs) do
    Multi.new()
    |> Multi.insert(:tenant, Tenant.changeset(%Tenant{}, attrs))
    |> Multi.run(:admin, fn _repo, %{tenant: tenant} ->
      Accounts.register_user(tenant, %{
        "email" => attrs["admin_email"],
        "password" => attrs["admin_password"],
        "role" => "admin"
      })
    end)
    |> Repo.transaction()
  end
end
