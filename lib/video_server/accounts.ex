defmodule VideoServer.Accounts do
  import Ecto.Query
  alias VideoServer.Repo
  alias VideoServer.Accounts.{Scope, User}
  alias VideoServer.Tenants.Tenant

  @api_salt "api token"
  @api_max_age 30 * 24 * 60 * 60

  def register_user(%Tenant{} = tenant, attrs) do
    %User{tenant_id: tenant.id}
    |> User.registration_changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, user} -> {:ok, %{user | tenant: tenant}}
      error -> error
    end
  end

  @doc "Admins add users to their own tenant only."
  def create_user(%Scope{} = scope, attrs) do
    if Scope.admin?(scope), do: register_user(scope.tenant, attrs), else: {:error, :forbidden}
  end

  def list_users(%Scope{tenant: tenant}) do
    Repo.all(from u in User, where: u.tenant_id == ^tenant.id, order_by: u.email)
  end

  @doc "Looks a user up by tenant slug + email and checks the password (constant-ish time)."
  def authenticate(tenant_slug, email, password) do
    user =
      with slug when is_binary(slug) <- tenant_slug,
           email when is_binary(email) <- email do
        Repo.one(
          from u in User,
            join: t in assoc(u, :tenant),
            where: t.slug == ^String.downcase(slug) and u.email == ^email,
            preload: [tenant: t]
        )
      else
        _ -> nil
      end

    if User.valid_password?(user, password), do: {:ok, user}, else: {:error, :invalid_credentials}
  end

  def get_user_with_tenant(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> Repo.one(from u in User, where: u.id == ^uuid, preload: :tenant)
      :error -> nil
    end
  end

  ## API bearer tokens (stateless, signed with the endpoint secret)

  def generate_api_token(%User{id: id}),
    do: Phoenix.Token.sign(VideoServerWeb.Endpoint, @api_salt, id)

  def verify_api_token(token) do
    with {:ok, id} <-
           Phoenix.Token.verify(VideoServerWeb.Endpoint, @api_salt, token, max_age: @api_max_age),
         %User{} = user <- get_user_with_tenant(id) do
      {:ok, user}
    else
      _ -> {:error, :invalid_token}
    end
  end
end
