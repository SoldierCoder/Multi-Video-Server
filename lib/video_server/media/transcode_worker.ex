defmodule VideoServer.Media.TranscodeWorker do
  @moduledoc "Turns an uploaded source file into multi-bitrate HLS."
  use Oban.Worker, queue: :transcode, max_attempts: 3

  alias VideoServer.Catalog
  alias VideoServer.Media.{FFmpeg, Storage}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"movie_id" => id}, attempt: attempt, max_attempts: max}) do
    case Catalog.get_movie_unscoped(id) do
      nil ->
        {:cancel, :movie_deleted}

      movie ->
        {:ok, movie} = Catalog.set_status(movie, %{status: "processing", error: nil})

        case transcode(movie) do
          {:ok, duration} ->
            {:ok, _} = Catalog.set_status(movie, %{status: "ready", duration_seconds: duration})
            :ok

          {:error, reason} = error ->
            if attempt >= max do
              Catalog.set_status(movie, %{status: "failed", error: inspect(reason)})
            end

            error
        end
    end
  end

  # Transcode into a scratch dir and swap it in, so half-written output is never served.
  defp transcode(movie) do
    source = Storage.source_path(movie)
    final = Storage.hls_dir(movie)
    scratch = final <> ".tmp"
    File.rm_rf!(scratch)
    all_renditions = Application.fetch_env!(:video_server, :renditions)

    with {:ok, probe} <- FFmpeg.probe(source),
         renditions = FFmpeg.select_renditions(all_renditions, probe.height),
         :ok <- FFmpeg.transcode_hls(source, scratch, renditions, probe.has_audio),
         {:ok, _} <- File.rm_rf(final),
         :ok <- File.rename(scratch, final) do
      {:ok, probe.duration}
    else
      error ->
        File.rm_rf(scratch)
        error
    end
  end
end
