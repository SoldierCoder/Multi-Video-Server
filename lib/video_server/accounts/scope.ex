defmodule VideoServer.Accounts.Scope do
  @moduledoc """
  The caller's identity. Every tenant-owned query takes a scope and filters by
  `scope.tenant.id`, so one tenant can never see another tenant's data.
  """
  alias VideoServer.Accounts.User

  defstruct [:user, :tenant]

  def for_user(%User{tenant: %VideoServer.Tenants.Tenant{} = tenant} = user),
    do: %__MODULE__{user: user, tenant: tenant}

  def for_user(nil), do: nil

  def admin?(%__MODULE__{user: %User{role: "admin"}}), do: true
  def admin?(_), do: false
end
