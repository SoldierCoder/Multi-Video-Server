defmodule VideoServer.Playback do
  @moduledoc """
  Signed, expiring playback URLs.

  The token sits in the URL *path* (`/stream/<token>/master.m3u8`), so the relative
  variant and segment URLs inside the playlists inherit it automatically. Players
  never need to send an Authorization header, and a URL only unlocks one movie of
  one tenant until it expires.
  """
  alias VideoServer.Accounts.Scope
  alias VideoServer.Catalog
  alias VideoServer.Catalog.Movie

  @salt "playback"

  def max_age, do: Application.fetch_env!(:video_server, :playback_token_max_age)

  def sign(%Scope{tenant: t}, %Movie{tenant_id: t_id, id: id, status: "ready"}) when t.id == t_id,
    do: {:ok, Phoenix.Token.sign(VideoServerWeb.Endpoint, @salt, %{"t" => t_id, "m" => id})}

  def sign(_, _), do: {:error, :not_playable}

  def url(scope, movie) do
    with {:ok, token} <- sign(scope, movie), do: {:ok, "/stream/#{token}/master.m3u8"}
  end

  @doc "Returns the ready movie a token grants access to."
  def verify(token) do
    with {:ok, %{"t" => t_id, "m" => id}} <-
           Phoenix.Token.verify(VideoServerWeb.Endpoint, @salt, token, max_age: max_age()),
         %Movie{tenant_id: ^t_id, status: "ready"} = movie <- Catalog.get_movie_unscoped(id) do
      {:ok, movie}
    else
      _ -> {:error, :invalid}
    end
  end
end
