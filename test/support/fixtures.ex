defmodule VideoServer.Fixtures do
  @moduledoc "Test data builders."
  alias VideoServer.{Accounts, Catalog, Tenants}
  alias VideoServer.Accounts.Scope

  @password "correct horse battery"

  def password, do: @password

  def tenant_fixture(attrs \\ %{}) do
    n = System.unique_integer([:positive])

    {:ok, %{tenant: tenant, admin: admin}} =
      attrs
      |> Enum.into(%{
        "name" => "Tenant #{n}",
        "slug" => "tenant-#{n}",
        "admin_email" => "admin#{n}@example.com",
        "admin_password" => @password
      })
      |> Tenants.create_tenant_with_admin()

    %{tenant: tenant, admin: admin, admin_scope: Scope.for_user(admin)}
  end

  def viewer_fixture(%{tenant: tenant}) do
    {:ok, user} =
      Accounts.register_user(tenant, %{
        "email" => "viewer#{System.unique_integer([:positive])}@example.com",
        "password" => @password,
        "role" => "viewer"
      })

    user
  end

  @doc "A tiny real video (2s, 320x240, with audio), generated once per test run."
  def sample_video_path do
    path = Path.expand("../../tmp/fixtures/sample.mp4", __DIR__)

    unless File.exists?(path) do
      File.mkdir_p!(Path.dirname(path))

      {_, 0} =
        System.cmd(
          "ffmpeg",
          ~w(-hide_banner -loglevel error -y
             -f lavfi -i testsrc=duration=2:size=320x240:rate=24
             -f lavfi -i sine=frequency=440:duration=2
             -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest) ++ [path]
        )
    end

    path
  end

  def upload_fixture(filename \\ "movie.mp4") do
    %Plug.Upload{path: sample_video_path(), filename: filename, content_type: "video/mp4"}
  end

  def movie_fixture(scope, attrs \\ %{}) do
    {:ok, movie} =
      Catalog.create_movie(scope, Enum.into(attrs, %{"title" => "A Movie"}), upload_fixture())

    movie
  end

  @doc "Marks a movie ready without running ffmpeg, and writes a stub playlist + segment."
  def make_ready(movie) do
    dir = VideoServer.Media.Storage.hls_dir(movie)
    File.mkdir_p!(Path.join(dir, "v0"))
    File.write!(Path.join(dir, "master.m3u8"), "#EXTM3U\nv0/index.m3u8\n")
    File.write!(Path.join([dir, "v0", "index.m3u8"]), "#EXTM3U\nseg_00000.ts\n")
    File.write!(Path.join([dir, "v0", "seg_00000.ts"]), "segment-bytes")
    {:ok, movie} = Catalog.set_status(movie, %{status: "ready", duration_seconds: 2.0})
    movie
  end
end
