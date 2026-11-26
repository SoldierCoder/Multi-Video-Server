defmodule VideoServer.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  @roles ~w(admin viewer)

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "users" do
    field :email, :string
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :role, :string, default: "viewer"
    belongs_to :tenant, VideoServer.Tenants.Tenant

    timestamps(type: :utc_datetime)
  end

  def roles, do: @roles

  def registration_changeset(user, attrs) do
    user
    |> cast(attrs, [:email, :password, :role])
    |> validate_required([:email, :password])
    |> validate_format(:email, ~r/^[^\s@]+@[^\s@]+$/, message: "must be a valid email")
    |> validate_length(:email, max: 160)
    |> validate_length(:password, min: 12, max: 72)
    |> validate_inclusion(:role, @roles)
    |> unique_constraint([:tenant_id, :email], error_key: :email)
    |> put_hashed_password()
  end

  defp put_hashed_password(%{valid?: true, changes: %{password: pw}} = cs) do
    cs |> put_change(:hashed_password, Pbkdf2.hash_pwd_salt(pw)) |> delete_change(:password)
  end

  defp put_hashed_password(cs), do: cs

  def valid_password?(%__MODULE__{hashed_password: hash}, pw)
      when is_binary(hash) and is_binary(pw),
      do: Pbkdf2.verify_pass(pw, hash)

  def valid_password?(_, _), do: Pbkdf2.no_user_verify()
end
