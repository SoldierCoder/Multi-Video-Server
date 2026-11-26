defmodule VideoServer.Repo.Migrations.CreateCoreTables do
  use Ecto.Migration

  def change do
    create table(:tenants, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :slug, :string, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:tenants, [:slug])

    create table(:users, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :tenant_id, references(:tenants, type: :binary_id, on_delete: :delete_all), null: false
      add :email, :citext, null: false
      add :hashed_password, :string, null: false
      add :role, :string, null: false, default: "viewer"
      timestamps(type: :utc_datetime)
    end

    create unique_index(:users, [:tenant_id, :email])

    create table(:movies, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :tenant_id, references(:tenants, type: :binary_id, on_delete: :delete_all), null: false
      add :title, :string, null: false
      add :description, :text
      add :status, :string, null: false, default: "pending"
      add :source_filename, :string
      add :duration_seconds, :float
      add :error, :text
      timestamps(type: :utc_datetime)
    end

    create index(:movies, [:tenant_id, :status])
  end
end
