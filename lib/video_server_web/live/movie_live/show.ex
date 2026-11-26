defmodule VideoServerWeb.MovieLive.Show do
  use VideoServerWeb, :live_view

  alias VideoServer.{Catalog, Playback}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    scope = socket.assigns.current_scope

    with {:ok, movie} <- Catalog.get_movie(scope, id),
         {:ok, url} <- Playback.url(scope, movie) do
      {:ok, assign(socket, movie: movie, src: url, page_title: movie.title)}
    else
      _ ->
        {:ok,
         socket
         |> put_flash(:error, "That movie isn't available.")
         |> push_navigate(to: ~p"/movies")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.link navigate={~p"/movies"} class="text-sm opacity-70 hover:opacity-100">
        <.icon name="hero-arrow-left" class="size-4" /> All movies
      </.link>

      <div class="overflow-hidden rounded-box bg-black shadow-lg">
        <video
          id="player"
          phx-hook="HlsPlayer"
          phx-update="ignore"
          data-src={@src}
          controls
          playsinline
          class="aspect-video w-full"
        ></video>
      </div>

      <.header>
        {@movie.title}
        <:subtitle :if={@movie.description}>{@movie.description}</:subtitle>
      </.header>
    </Layouts.app>
    """
  end
end
