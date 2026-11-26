defmodule VideoServerWeb.MovieLive.Index do
  use VideoServerWeb, :live_view

  alias VideoServer.Catalog
  alias VideoServer.Accounts.Scope
  alias VideoServer.Media.Storage

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    if connected?(socket), do: Catalog.subscribe(scope)

    socket =
      socket
      |> assign(:admin?, Scope.admin?(scope))
      |> assign(:form, to_form(Catalog.change_movie()))
      |> stream(:movies, Catalog.list_movies(scope))

    socket =
      if socket.assigns.admin? do
        allow_upload(socket, :file,
          accept: Storage.allowed_extensions(),
          max_entries: 1,
          max_file_size: 20_000_000_000,
          chunk_size: 1_000_000
        )
      else
        socket
      end

    {:ok, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        Movies
        <:subtitle>
          {if @admin?,
            do: "Upload a file and it will be transcoded to HLS.",
            else: "Pick something to watch."}
        </:subtitle>
      </.header>

      <section :if={@admin?} class="rounded-box border border-base-300 p-5">
        <.form for={@form} id="upload-form" phx-change="validate" phx-submit="save" class="space-y-4">
          <div class="grid gap-4 sm:grid-cols-2">
            <.input field={@form[:title]} label="Title" required />
            <.input field={@form[:description]} label="Description" />
          </div>

          <div
            class="rounded-box border-2 border-dashed border-base-300 p-6 text-center transition hover:border-primary"
            phx-drop-target={@uploads.file.ref}
          >
            <.live_file_input
              upload={@uploads.file}
              class="file-input file-input-bordered w-full max-w-md"
            />
            <p class="mt-2 text-xs opacity-60">or drag a video here</p>
          </div>

          <div :for={entry <- @uploads.file.entries} class="space-y-1">
            <div class="flex justify-between text-sm">
              <span class="truncate">{entry.client_name}</span>
              <span>{entry.progress}%</span>
            </div>
            <progress class="progress progress-primary w-full" value={entry.progress} max="100" />
            <p :for={err <- upload_errors(@uploads.file, entry)} class="text-sm text-error">
              {upload_error(err)}
            </p>
          </div>

          <.button variant="primary" phx-disable-with="Uploading…">Upload</.button>
        </.form>
      </section>

      <div id="movies" phx-update="stream" class="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        <div id="movies-empty" class="hidden only:block col-span-full text-center opacity-60 py-10">
          No movies yet.
        </div>
        <div
          :for={{dom_id, movie} <- @streams.movies}
          id={dom_id}
          class="group rounded-box border border-base-300 p-4 flex flex-col gap-3 transition hover:shadow-md hover:-translate-y-0.5"
        >
          <div class="flex items-start justify-between gap-2">
            <h3 class="font-semibold leading-tight">{movie.title}</h3>
            <span class={["badge badge-sm", status_class(movie.status)]}>{movie.status}</span>
          </div>
          <p :if={movie.description} class="text-sm opacity-70 line-clamp-2">{movie.description}</p>
          <p :if={movie.duration_seconds} class="text-xs opacity-60">
            {format_duration(movie.duration_seconds)}
          </p>
          <p :if={movie.error} class="text-xs text-error line-clamp-3">{movie.error}</p>
          <div class="mt-auto flex items-center gap-2">
            <.button
              :if={movie.status == "ready"}
              navigate={~p"/movies/#{movie.id}"}
              variant="primary"
            >
              <.icon name="hero-play-solid" class="size-4" /> Watch
            </.button>
            <button
              :if={@admin?}
              phx-click="delete"
              phx-value-id={movie.id}
              data-confirm={"Delete \"#{movie.title}\"? This removes the video files too."}
              class="btn btn-ghost btn-sm ml-auto"
            >
              <.icon name="hero-trash" class="size-4" />
            </button>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("validate", %{"movie" => params}, socket) do
    {:noreply,
     assign(
       socket,
       :form,
       to_form(Catalog.change_movie(%Catalog.Movie{}, params), action: :validate)
     )}
  end

  def handle_event("save", %{"movie" => params}, socket) do
    scope = socket.assigns.current_scope

    results =
      consume_uploaded_entries(socket, :file, fn %{path: path}, entry ->
        {:ok, Catalog.create_movie(scope, params, %{path: path, filename: entry.client_name})}
      end)

    case results do
      [{:ok, movie}] ->
        {:noreply,
         socket
         |> put_flash(:info, "\"#{movie.title}\" uploaded; transcoding has started.")
         |> assign(:form, to_form(Catalog.change_movie()))}

      [{:error, %Ecto.Changeset{} = cs}] ->
        {:noreply, assign(socket, :form, to_form(cs, action: :insert))}

      [{:error, reason}] ->
        {:noreply, put_flash(socket, :error, "Upload failed: #{inspect(reason)}")}

      [] ->
        {:noreply, put_flash(socket, :error, "Choose a video file first.")}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    with {:ok, movie} <- Catalog.get_movie(scope, id),
         {:ok, _} <- Catalog.delete_movie(scope, movie) do
      {:noreply, put_flash(socket, :info, "Deleted.")}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not delete that movie.")}
    end
  end

  @impl true
  def handle_info({:movie, :deleted, movie}, socket),
    do: {:noreply, stream_delete(socket, :movies, movie)}

  def handle_info({:movie, _event, movie}, socket) do
    if socket.assigns.admin? or movie.status == "ready" do
      {:noreply, stream_insert(socket, :movies, movie, at: 0)}
    else
      {:noreply, socket}
    end
  end

  defp status_class("ready"), do: "badge-success"
  defp status_class("processing"), do: "badge-info"
  defp status_class("failed"), do: "badge-error"
  defp status_class(_), do: "badge-ghost"

  defp upload_error(:too_large), do: "File is too large."
  defp upload_error(:not_accepted), do: "That file type isn't supported."
  defp upload_error(:too_many_files), do: "One file at a time."
  defp upload_error(other), do: inspect(other)

  def format_duration(seconds) do
    total = round(seconds)
    h = div(total, 3600)
    m = div(rem(total, 3600), 60)
    s = rem(total, 60)
    pad = &String.pad_leading(Integer.to_string(&1), 2, "0")
    if h > 0, do: "#{h}:#{pad.(m)}:#{pad.(s)}", else: "#{m}:#{pad.(s)}"
  end
end
