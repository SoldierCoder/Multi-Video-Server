defmodule VideoServerWeb.ApiTest do
  use VideoServerWeb.ConnCase, async: true
  use Oban.Testing, repo: VideoServer.Repo

  import VideoServer.Fixtures
  alias VideoServer.Accounts

  defp authed(conn, user),
    do: put_req_header(conn, "authorization", "Bearer " <> Accounts.generate_api_token(user))

  test "sign up a tenant, log in, and call /me", %{conn: conn} do
    conn =
      post(conn, ~p"/api/tenants", %{
        "name" => "Acme",
        "slug" => "acme",
        "admin_email" => "boss@acme.test",
        "admin_password" => password()
      })

    assert %{"token" => token, "tenant" => %{"slug" => "acme"}, "user" => user} =
             json_response(conn, 201)

    refute Map.has_key?(user, "hashed_password")

    conn =
      build_conn()
      |> post(~p"/api/session", %{
        "tenant" => "acme",
        "email" => "boss@acme.test",
        "password" => password()
      })

    assert %{"token" => _} = json_response(conn, 200)

    conn = build_conn() |> put_req_header("authorization", "Bearer " <> token) |> get(~p"/api/me")

    assert %{"tenant" => %{"slug" => "acme"}, "user" => %{"role" => "admin"}} =
             json_response(conn, 200)
  end

  test "bad login and missing token are 401", %{conn: conn} do
    %{tenant: t, admin: a} = tenant_fixture()

    assert json_response(
             post(conn, ~p"/api/session", %{
               "tenant" => t.slug,
               "email" => a.email,
               "password" => "nope"
             }),
             401
           )

    assert json_response(get(build_conn(), ~p"/api/movies"), 401)

    assert json_response(
             build_conn()
             |> put_req_header("authorization", "Bearer junk")
             |> get(~p"/api/movies"),
             401
           )
  end

  test "validation errors are 422", %{conn: conn} do
    conn = post(conn, ~p"/api/tenants", %{"name" => "", "slug" => "!!"})
    assert %{"errors" => %{"slug" => _, "name" => _}} = json_response(conn, 422)
  end

  describe "movies" do
    setup do
      a = tenant_fixture()
      b = tenant_fixture()
      %{a: a, b: b}
    end

    test "admin uploads, it's queued, and the full lifecycle works", %{conn: conn, a: a} do
      conn =
        conn
        |> authed(a.admin)
        |> post(~p"/api/movies", %{"title" => "Big Buck", "file" => upload_fixture()})

      assert %{"data" => %{"id" => id, "status" => "pending"}} = json_response(conn, 202)
      assert_enqueued(worker: VideoServer.Media.TranscodeWorker, args: %{movie_id: id})

      # not ready -> no playback URL
      assert json_response(
               build_conn() |> authed(a.admin) |> get(~p"/api/movies/#{id}/playback"),
               409
             )

      make_ready(VideoServer.Catalog.get_movie_unscoped(id))

      conn = build_conn() |> authed(a.admin) |> get(~p"/api/movies/#{id}/playback")
      assert %{"url" => url} = json_response(conn, 200)
      path = URI.parse(url).path
      assert path =~ ~r"^/stream/[^/]+/master\.m3u8$"

      # stream the master playlist, then a variant segment via the same token
      conn = get(build_conn(), path)
      assert response(conn, 200) =~ "#EXTM3U"
      assert ["application/vnd.apple.mpegurl" <> _] = get_resp_header(conn, "content-type")

      seg = String.replace(path, "master.m3u8", "v0/seg_00000.ts")
      assert response(get(build_conn(), seg), 200) == "segment-bytes"

      conn =
        build_conn() |> authed(a.admin) |> patch(~p"/api/movies/#{id}", %{"title" => "Renamed"})

      assert %{"data" => %{"title" => "Renamed"}} = json_response(conn, 200)

      assert response(build_conn() |> authed(a.admin) |> delete(~p"/api/movies/#{id}"), 204)
      assert json_response(build_conn() |> authed(a.admin) |> get(~p"/api/movies/#{id}"), 404)
      assert response(get(build_conn(), path), 403)
    end

    test "upload without a file or with a bad type", %{conn: conn, a: a} do
      assert json_response(
               conn |> authed(a.admin) |> post(~p"/api/movies", %{"title" => "x"}),
               400
             )

      conn =
        build_conn()
        |> authed(a.admin)
        |> post(~p"/api/movies", %{"title" => "x", "file" => upload_fixture("x.exe")})

      assert json_response(conn, 415)
    end

    test "tenant B can't see, play, edit or delete tenant A's movie", %{conn: conn, a: a, b: b} do
      movie = a.admin_scope |> movie_fixture() |> make_ready()

      assert %{"data" => []} = json_response(conn |> authed(b.admin) |> get(~p"/api/movies"), 200)

      for req <- [
            &get(&1, ~p"/api/movies/#{movie.id}"),
            &get(&1, ~p"/api/movies/#{movie.id}/playback"),
            &patch(&1, ~p"/api/movies/#{movie.id}", %{"title" => "pwned"}),
            &delete(&1, ~p"/api/movies/#{movie.id}")
          ] do
        assert json_response(req.(build_conn() |> authed(b.admin)), 404)
      end

      assert VideoServer.Catalog.get_movie_unscoped(movie.id).title == "A Movie"
    end

    test "viewers can watch but not upload or delete", %{conn: conn, a: a} do
      viewer = viewer_fixture(a)
      movie = a.admin_scope |> movie_fixture() |> make_ready()

      assert %{"data" => [_]} = json_response(conn |> authed(viewer) |> get(~p"/api/movies"), 200)

      assert %{"url" => _} =
               json_response(
                 build_conn() |> authed(viewer) |> get(~p"/api/movies/#{movie.id}/playback"),
                 200
               )

      assert json_response(
               build_conn()
               |> authed(viewer)
               |> post(~p"/api/movies", %{"title" => "x", "file" => upload_fixture()}),
               403
             )

      assert json_response(
               build_conn() |> authed(viewer) |> delete(~p"/api/movies/#{movie.id}"),
               403
             )

      assert json_response(build_conn() |> authed(viewer) |> get(~p"/api/users"), 403)
    end

    test "admins manage users in their tenant only", %{conn: conn, a: a} do
      conn =
        conn
        |> authed(a.admin)
        |> post(~p"/api/users", %{
          "email" => "new@a.test",
          "password" => password(),
          "role" => "viewer"
        })

      assert %{"data" => %{"tenant_id" => tid}} = json_response(conn, 201)
      assert tid == a.tenant.id

      assert %{"data" => users} =
               json_response(build_conn() |> authed(a.admin) |> get(~p"/api/users"), 200)

      assert length(users) == 2
    end
  end

  describe "stream endpoint" do
    test "rejects forged tokens and traversal", %{conn: conn} do
      a = tenant_fixture()
      movie = a.admin_scope |> movie_fixture() |> make_ready()
      {:ok, token} = VideoServer.Playback.sign(a.admin_scope, movie)

      assert response(get(conn, "/stream/forged/master.m3u8"), 403)
      assert response(get(build_conn(), "/stream/#{token}/source.mp4"), 404)
      assert response(get(build_conn(), "/stream/#{token}/v0/..%2F..%2Fsource.mp4"), 404)
      assert response(get(build_conn(), "/stream/#{token}/v0/missing.ts"), 404)
    end
  end
end
