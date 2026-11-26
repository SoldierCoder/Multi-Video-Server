defmodule VideoServer.Media.Storage do
  @moduledoc """
  Local-disk layout, partitioned by tenant:

      <media_root>/<tenant_id>/<movie_id>/source.<ext>
      <media_root>/<tenant_id>/<movie_id>/hls/master.m3u8
      <media_root>/<tenant_id>/<movie_id>/hls/v0/index.m3u8, seg_00000.ts, ...
  """
  alias VideoServer.Catalog.Movie

  @allowed_ext ~w(.mp4 .mov .mkv .webm .avi .m4v .mpg .mpeg .ts)

  def root, do: Application.fetch_env!(:video_server, :media_root)

  def movie_dir(%Movie{tenant_id: t, id: id}), do: Path.join([root(), t, id])
  def hls_dir(movie), do: Path.join(movie_dir(movie), "hls")
  def source_path(%Movie{source_filename: name} = movie), do: Path.join(movie_dir(movie), name)

  def allowed_extensions, do: @allowed_ext

  def store_source(%Movie{} = movie, tmp_path, original_filename) do
    ext = original_filename |> to_string() |> Path.extname() |> String.downcase()

    if ext in @allowed_ext do
      name = "source" <> ext
      dir = movie_dir(movie)

      with :ok <- File.mkdir_p(dir),
           {:ok, _} <- File.copy(tmp_path, Path.join(dir, name)) do
        {:ok, name}
      else
        error ->
          delete(movie)
          error
      end
    else
      {:error, :unsupported_format}
    end
  end

  def delete(%Movie{} = movie), do: File.rm_rf(movie_dir(movie))

  @segment ~r/\A[A-Za-z0-9_-]{1,64}\.(m3u8|ts|m4s|mp4)\z/
  @variant ~r/\Av\d{1,2}\z/

  @doc """
  Resolves a playback request path (e.g. `["v0", "seg_00001.ts"]`) to a file inside
  the movie's HLS directory. Only known-safe shapes are accepted, which rules out
  `..`, absolute paths and odd encodings.
  """
  def resolve_hls_file(%Movie{} = movie, path_parts) do
    valid? =
      case path_parts do
        [file] -> file =~ @segment
        [variant, file] -> variant =~ @variant and file =~ @segment
        _ -> false
      end

    full = if valid?, do: Path.join([hls_dir(movie) | path_parts])

    if valid? and File.regular?(full), do: {:ok, full}, else: {:error, :not_found}
  end

  def content_type(path) do
    case Path.extname(path) do
      ".m3u8" -> "application/vnd.apple.mpegurl"
      ".ts" -> "video/mp2t"
      ".m4s" -> "video/iso.segment"
      ".mp4" -> "video/mp4"
    end
  end
end
