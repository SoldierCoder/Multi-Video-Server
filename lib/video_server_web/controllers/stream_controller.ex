defmodule VideoServerWeb.StreamController do
  @moduledoc """
  Serves HLS playlists and segments: `GET /stream/:token/*path`.
  Access is granted only by the signed token, which binds tenant + movie.
  """
  use VideoServerWeb, :controller

  alias VideoServer.Playback
  alias VideoServer.Media.Storage

  def show(conn, %{"token" => token, "path" => parts}) do
    with {:ok, movie} <- Playback.verify(token),
         {:ok, file} <- Storage.resolve_hls_file(movie, parts) do
      # Segments never change once written; playlists are tiny, so cache briefly.
      cache =
        if String.ends_with?(file, ".m3u8"),
          do: "private, max-age=60",
          else: "private, max-age=86400, immutable"

      conn
      |> put_resp_content_type(Storage.content_type(file), nil)
      |> put_resp_header("cache-control", cache)
      |> put_resp_header("access-control-allow-origin", "*")
      |> send_file(200, file)
    else
      {:error, :invalid} -> send_resp(conn, 403, "forbidden")
      {:error, :not_found} -> send_resp(conn, 404, "not found")
    end
  end
end
