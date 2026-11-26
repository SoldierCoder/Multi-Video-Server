defmodule VideoServerWeb.Api.MovieController do
  use VideoServerWeb, :controller

  alias VideoServer.{Catalog, Playback}
  alias VideoServerWeb.Api.JSON, as: J

  action_fallback VideoServerWeb.Api.FallbackController

  def index(conn, _params) do
    json(conn, %{data: Enum.map(Catalog.list_movies(conn.assigns.current_scope), &J.movie/1)})
  end

  def show(conn, %{"id" => id}) do
    with {:ok, movie} <- Catalog.get_movie(conn.assigns.current_scope, id) do
      json(conn, %{data: J.movie(movie)})
    end
  end

  # multipart: title, description, file
  def create(conn, params) do
    with %Plug.Upload{} = upload <- params["file"] || {:error, :missing_file},
         {:ok, movie} <- Catalog.create_movie(conn.assigns.current_scope, params, upload) do
      conn |> put_status(:accepted) |> json(%{data: J.movie(movie)})
    end
  end

  def update(conn, %{"id" => id} = params) do
    scope = conn.assigns.current_scope

    with {:ok, movie} <- Catalog.get_movie(scope, id),
         {:ok, movie} <-
           Catalog.update_movie(scope, movie, Map.take(params, ~w(title description))) do
      json(conn, %{data: J.movie(movie)})
    end
  end

  def delete(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with {:ok, movie} <- Catalog.get_movie(scope, id),
         {:ok, _} <- Catalog.delete_movie(scope, movie) do
      send_resp(conn, :no_content, "")
    end
  end

  # GET /api/movies/:id/playback -> signed HLS URL
  def playback(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with {:ok, movie} <- Catalog.get_movie(scope, id),
         {:ok, path} <- Playback.url(scope, movie) do
      json(conn, %{
        url: url(conn, ~p"/") |> URI.merge(path) |> to_string(),
        expires_in: Playback.max_age()
      })
    end
  end
end
