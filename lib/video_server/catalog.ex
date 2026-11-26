defmodule VideoServer.Catalog do
  @moduledoc """
  Tenant-scoped movie catalog. Every public function takes a `Scope`; queries are
  always filtered by the scope's tenant, so ids from another tenant are simply not found.
  """
  import Ecto.Query
  alias Ecto.Multi
  alias VideoServer.Repo
  alias VideoServer.Accounts.Scope
  alias VideoServer.Catalog.Movie
  alias VideoServer.Media.{Storage, TranscodeWorker}

  def subscribe(%Scope{tenant: t}), do: Phoenix.PubSub.subscribe(VideoServer.PubSub, topic(t.id))

  defp topic(tenant_id), do: "movies:" <> tenant_id

  @doc "Admins see every movie; viewers only see ready ones."
  def list_movies(%Scope{} = scope) do
    Movie
    |> where(tenant_id: ^scope.tenant.id)
    |> then(fn q -> if Scope.admin?(scope), do: q, else: where(q, status: "ready") end)
    |> order_by(desc: :inserted_at)
    |> Repo.all()
  end

  def get_movie(%Scope{} = scope, id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Movie{} = movie <- Repo.get_by(Movie, id: uuid, tenant_id: scope.tenant.id),
         true <- Scope.admin?(scope) or movie.status == "ready" do
      {:ok, movie}
    else
      _ -> {:error, :not_found}
    end
  end

  def change_movie(movie \\ %Movie{}, attrs \\ %{}), do: Movie.changeset(movie, attrs)

  @doc """
  Stores the uploaded file, then inserts the movie and its transcode job in one
  transaction.

  The copy happens *before* the transaction on purpose: copying a multi-GB file
  can take far longer than a DB connection may be held. If the insert fails, the
  copied file is removed, so there are never orphaned rows or files.
  """
  def create_movie(%Scope{} = scope, attrs, %{path: path, filename: filename}) do
    if Scope.admin?(scope) do
      movie = %Movie{id: Ecto.UUID.generate(), tenant_id: scope.tenant.id}
      changeset = Movie.changeset(movie, attrs)

      with {:ok, _} <- Ecto.Changeset.apply_action(changeset, :insert),
           {:ok, name} <- Storage.store_source(movie, path, filename) do
        Multi.new()
        |> Multi.insert(:movie, Ecto.Changeset.put_change(changeset, :source_filename, name))
        |> Oban.insert(:job, fn %{movie: m} -> TranscodeWorker.new(%{movie_id: m.id}) end)
        |> Repo.transaction()
        |> case do
          {:ok, %{movie: movie}} ->
            broadcast(movie)
            {:ok, movie}

          {:error, _step, reason, _} ->
            Storage.delete(movie)
            {:error, reason}
        end
      end
    else
      {:error, :forbidden}
    end
  end

  def update_movie(%Scope{} = scope, %Movie{} = movie, attrs) do
    with :ok <- authorize(scope, movie) do
      movie |> Movie.changeset(attrs) |> Repo.update() |> tap_broadcast()
    end
  end

  def delete_movie(%Scope{} = scope, %Movie{} = movie) do
    with :ok <- authorize(scope, movie),
         {:ok, movie} <- Repo.delete(movie) do
      Storage.delete(movie)
      broadcast(movie, :deleted)
      {:ok, movie}
    end
  end

  defp authorize(scope, movie) do
    if Scope.admin?(scope) and movie.tenant_id == scope.tenant.id,
      do: :ok,
      else: {:error, :forbidden}
  end

  ## Internal API for the transcoder and stream controller (not scope-checked on purpose)

  def get_movie_unscoped(id), do: Repo.get(Movie, id)

  def set_status(%Movie{} = movie, attrs) do
    movie |> Movie.status_changeset(attrs) |> Repo.update() |> tap_broadcast()
  end

  defp tap_broadcast({:ok, movie} = ok) do
    broadcast(movie)
    ok
  end

  defp tap_broadcast(other), do: other

  defp broadcast(%Movie{} = movie, event \\ :updated) do
    Phoenix.PubSub.broadcast(VideoServer.PubSub, topic(movie.tenant_id), {:movie, event, movie})
  end
end
