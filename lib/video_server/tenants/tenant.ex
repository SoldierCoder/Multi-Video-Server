defmodule VideoServer.Tenants.Tenant do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "tenants" do
    field :name, :string
    field :slug, :string

    timestamps(type: :utc_datetime)
  end

  def changeset(tenant, attrs) do
    tenant
    |> cast(attrs, [:name, :slug])
    |> validate_required([:name, :slug])
    |> update_change(:slug, &String.downcase/1)
    |> validate_length(:name, max: 120)
    |> validate_length(:slug, min: 2, max: 63)
    |> validate_format(:slug, ~r/^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$/,
      message: "must be lowercase letters, digits and dashes"
    )
    |> unique_constraint(:slug)
  end
end
