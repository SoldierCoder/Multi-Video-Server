defmodule VideoServer.MediaTest do
  use VideoServer.DataCase, async: false
  use Oban.Testing, repo: VideoServer.Repo

  import VideoServer.Fixtures
  alias VideoServer.{Catalog, Playback}
  alias VideoServer.Media.{FFmpeg, Storage, TranscodeWorker}

  describe "ffmpeg helpers" do
    test "probe reads duration, height and audio" do
      assert {:ok, probe} = FFmpeg.probe(sample_video_path())
      assert_in_delta probe.duration, 2.0, 0.2
      assert probe.height == 240
      assert probe.has_audio
    end

    test "probe fails cleanly on a non-video" do
      path = Path.join(System.tmp_dir!(), "not_video_#{System.unique_integer()}.mp4")
      File.write!(path, "hello")
      assert {:error, _} = FFmpeg.probe(path)
    end

    test "renditions never upscale but always keep one" do
      r = [%{height: 720}, %{height: 360}, %{height: 1080}]
      assert Enum.map(FFmpeg.select_renditions(r, 720), & &1.height) == [360, 720]
      assert Enum.map(FFmpeg.select_renditions(r, 2160), & &1.height) == [360, 720, 1080]
      assert Enum.map(FFmpeg.select_renditions(r, 240), & &1.height) == [360]
    end

    test "hls args map every rendition, with or without audio" do
      r = [
        %{height: 360, video_bitrate: "800k", audio_bitrate: "96k"},
        %{height: 720, video_bitrate: "2800k", audio_bitrate: "128k"}
      ]

      args = FFmpeg.hls_args("in.mp4", "out", r, true)
      assert "[0:v]split=2[v0][v1];[v0]scale=-2:360[v0out];[v1]scale=-2:720[v1out]" in args
      assert "v:0,a:0 v:1,a:1" in args
      assert "master.m3u8" in args

      args = FFmpeg.hls_args("in.mp4", "out", r, false)
      assert "v:0 v:1" in args
      refute "aac" in args
    end
  end

  describe "transcode worker (runs real ffmpeg)" do
    test "produces a playable HLS ladder and marks the movie ready" do
      %{admin_scope: scope} = tenant_fixture()
      movie = movie_fixture(scope)

      assert :ok = perform_job(TranscodeWorker, %{movie_id: movie.id})

      {:ok, movie} = Catalog.get_movie(scope, movie.id)
      assert movie.status == "ready"
      assert_in_delta movie.duration_seconds, 2.0, 0.2

      hls = Storage.hls_dir(movie)
      master = File.read!(Path.join(hls, "master.m3u8"))
      assert master =~ "#EXT-X-STREAM-INF"
      assert master =~ "v0/index.m3u8"

      variant = File.read!(Path.join([hls, "v0", "index.m3u8"]))
      assert variant =~ "#EXT-X-ENDLIST"
      assert [_ | _] = Path.wildcard(Path.join([hls, "v0", "*.ts"]))
      refute File.exists?(hls <> ".tmp")
    end

    test "a corrupt source is marked failed on the last attempt" do
      %{admin_scope: scope} = tenant_fixture()
      movie = movie_fixture(scope)
      File.write!(Storage.source_path(movie), "not a video")

      assert {:error, _} = perform_job(TranscodeWorker, %{movie_id: movie.id}, attempt: 1)
      assert Catalog.get_movie_unscoped(movie.id).status == "processing"

      assert {:error, _} = perform_job(TranscodeWorker, %{movie_id: movie.id}, attempt: 3)
      failed = Catalog.get_movie_unscoped(movie.id)
      assert failed.status == "failed"
      assert failed.error
    end

    test "a deleted movie cancels the job" do
      assert {:cancel, :movie_deleted} =
               perform_job(TranscodeWorker, %{movie_id: Ecto.UUID.generate()})
    end
  end

  describe "playback tokens" do
    setup do
      a = tenant_fixture()
      b = tenant_fixture()
      %{a: a, b: b, movie: movie_fixture(a.admin_scope)}
    end

    test "not issued for movies that aren't ready", %{a: a, movie: movie} do
      assert {:error, :not_playable} = Playback.sign(a.admin_scope, movie)
    end

    test "not issued for another tenant's movie", %{b: b, movie: movie} do
      assert {:error, :not_playable} = Playback.sign(b.admin_scope, make_ready(movie))
    end

    test "verify returns the movie, and stops working once it's deleted", %{a: a, movie: movie} do
      movie = make_ready(movie)
      {:ok, token} = Playback.sign(a.admin_scope, movie)
      assert {:ok, %{id: id}} = Playback.verify(token)
      assert id == movie.id

      Catalog.delete_movie(a.admin_scope, movie)
      assert {:error, :invalid} = Playback.verify(token)
    end

    test "path resolution rejects traversal and unknown shapes", %{movie: movie} do
      movie = make_ready(movie)
      assert {:ok, _} = Storage.resolve_hls_file(movie, ["master.m3u8"])
      assert {:ok, _} = Storage.resolve_hls_file(movie, ["v0", "seg_00000.ts"])

      for bad <- [
            ["..", "source.mp4"],
            ["v0", "..", "..", "source.mp4"],
            ["../source.mp4"],
            ["source.mp4"],
            ["v0", "x.exe"],
            ["C:", "Windows"],
            []
          ] do
        assert {:error, :not_found} = Storage.resolve_hls_file(movie, bad),
               "accepted #{inspect(bad)}"
      end
    end
  end
end
