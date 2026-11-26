defmodule VideoServer.Catalog.Movie do
  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(pending processing ready failed)

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "movies" do
    field :title, :string
    field :description, :string
    field :status, :string, default: "pending"
    field :source_filename, :string
    field :duration_seconds, :float
    field :error, :string
    belongs_to :tenant, VideoServer.Tenants.Tenant

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def changeset(movie, attrs) do
    movie
    |> cast(attrs, [:title, :description])
    |> validate_required([:title])
    |> validate_length(:title, max: 200)
    |> validate_length(:description, max: 5000)
  end

  def status_changeset(movie, attrs) do
    movie
    |> cast(attrs, [:status, :duration_seconds, :error, :source_filename])
    |> validate_inclusion(:status, @statuses)
  end
end
