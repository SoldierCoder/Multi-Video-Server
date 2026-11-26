defmodule VideoServer.Media.FFmpeg do
  @moduledoc "Thin wrapper around the ffprobe/ffmpeg CLIs for HLS packaging."

  defmodule Probe do
    @moduledoc false
    defstruct [:duration, :height, :has_audio]
  end

  def probe(path) do
    args = ~w(-v error -print_format json -show_format -show_streams) ++ [path]

    with {:ok, out} <- run(:ffprobe, args),
         {:ok, %{"streams" => streams} = info} <- Jason.decode(out),
         {:ok, video} <- find_video(streams) do
      {:ok,
       %Probe{
         duration: parse_float(get_in(info, ["format", "duration"])),
         height: video["height"],
         has_audio: Enum.any?(streams, &(&1["codec_type"] == "audio"))
       }}
    end
  end

  defp find_video(streams) do
    case Enum.find(streams, &(&1["codec_type"] == "video")) do
      nil -> {:error, :no_video_stream}
      video -> {:ok, video}
    end
  end

  @doc """
  Picks renditions no taller than the source (never upscale), keeping at least
  the smallest one so tiny sources still produce output.
  """
  def select_renditions(renditions, source_height) do
    sorted = Enum.sort_by(renditions, & &1.height)

    case Enum.filter(sorted, &(&1.height <= (source_height || 0))) do
      [] -> [hd(sorted)]
      fitting -> fitting
    end
  end

  @doc "Builds the ffmpeg argument list for adaptive-bitrate HLS output."
  def hls_args(input, out_dir, renditions, has_audio) do
    indexed = Enum.with_index(renditions)
    n = length(renditions)
    splits = Enum.map_join(indexed, fn {_, i} -> "[v#{i}]" end)
    scales = Enum.map_join(indexed, ";", fn {r, i} -> "[v#{i}]scale=-2:#{r.height}[v#{i}out]" end)

    per_stream =
      Enum.flat_map(indexed, fn {r, i} ->
        video = [
          "-map",
          "[v#{i}out]",
          "-c:v:#{i}",
          "libx264",
          "-b:v:#{i}",
          r.video_bitrate,
          "-maxrate:v:#{i}",
          r.video_bitrate,
          "-bufsize:v:#{i}",
          r.video_bitrate
        ]

        audio =
          if has_audio,
            do: ["-map", "a:0", "-c:a:#{i}", "aac", "-b:a:#{i}", r.audio_bitrate],
            else: []

        video ++ audio
      end)

    stream_map =
      Enum.map_join(indexed, " ", fn {_, i} ->
        if has_audio, do: "v:#{i},a:#{i}", else: "v:#{i}"
      end)

    ["-hide_banner", "-y", "-i", input, "-filter_complex", "[0:v]split=#{n}#{splits};#{scales}"] ++
      per_stream ++
      [
        "-preset",
        "veryfast",
        "-pix_fmt",
        "yuv420p",
        "-g",
        "48",
        "-keyint_min",
        "48",
        "-sc_threshold",
        "0",
        "-f",
        "hls",
        "-hls_time",
        "6",
        "-hls_playlist_type",
        "vod",
        "-hls_segment_filename",
        Path.join([out_dir, "v%v", "seg_%05d.ts"]),
        "-master_pl_name",
        "master.m3u8",
        "-var_stream_map",
        stream_map,
        Path.join([out_dir, "v%v", "index.m3u8"])
      ]
  end

  def transcode_hls(input, out_dir, renditions, has_audio) do
    File.mkdir_p!(out_dir)

    case run(:ffmpeg, hls_args(input, out_dir, renditions, has_audio)) do
      {:ok, _} -> :ok
      error -> error
    end
  end

  defp run(name, args) do
    case System.find_executable(to_string(name)) do
      nil ->
        {:error, {:executable_not_found, name}}

      exe ->
        case System.cmd(exe, args, stderr_to_stdout: name == :ffmpeg) do
          {out, 0} -> {:ok, out}
          {out, code} -> {:error, {:exit, code, String.slice(out, -2000, 2000)}}
        end
    end
  end

  defp parse_float(nil), do: nil

  defp parse_float(s) do
    case Float.parse(s) do
      {f, _} -> f
      :error -> nil
    end
  end
end
