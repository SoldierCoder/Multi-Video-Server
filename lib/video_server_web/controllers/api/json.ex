defmodule VideoServerWeb.Api.JSON do
  @moduledoc "Serializers shared by the API controllers. Never exposes password hashes or disk paths."

  def tenant(t), do: %{id: t.id, name: t.name, slug: t.slug}

  def user(u), do: %{id: u.id, email: u.email, role: u.role, tenant_id: u.tenant_id}

  def movie(m) do
    %{
      id: m.id,
      title: m.title,
      description: m.description,
      status: m.status,
      duration_seconds: m.duration_seconds,
      error: m.error,
      inserted_at: m.inserted_at,
      updated_at: m.updated_at
    }
  end
end
