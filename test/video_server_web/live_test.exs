defmodule VideoServerWeb.LiveTest do
  use VideoServerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import VideoServer.Fixtures

  defp log_in(conn, user) do
    conn
    |> post(~p"/login", %{
      "user" => %{"tenant" => user.tenant.slug, "email" => user.email, "password" => password()}
    })
    |> recycle()
  end

  test "login page, bad login, and redirect when signed out", %{conn: conn} do
    assert html_response(get(conn, ~p"/login"), 200) =~ "Sign in"
    assert redirected_to(get(build_conn(), ~p"/")) == ~p"/login"
    assert {:error, {:redirect, %{to: "/login"}}} = live(build_conn(), ~p"/movies")

    conn =
      post(build_conn(), ~p"/login", %{
        "user" => %{"tenant" => "x", "email" => "a@b.c", "password" => "nope"}
      })

    assert html_response(conn, 200) =~ "Invalid tenant, email or password"
  end

  test "admin sees the upload form and all movies; viewer sees only ready ones", %{conn: conn} do
    ctx = tenant_fixture()
    pending = movie_fixture(ctx.admin_scope, %{"title" => "Still Cooking"})
    ready = ctx.admin_scope |> movie_fixture(%{"title" => "Ready Now"}) |> make_ready()

    conn = log_in(conn, ctx.admin)
    {:ok, view, html} = live(conn, ~p"/movies")
    assert html =~ "Still Cooking"
    assert html =~ "Ready Now"
    assert has_element?(view, "#upload-form")

    viewer = viewer_fixture(ctx) |> VideoServer.Repo.preload(:tenant)
    {:ok, view, html} = live(log_in(build_conn(), viewer), ~p"/movies")
    refute html =~ "Still Cooking"
    assert html =~ "Ready Now"
    refute has_element?(view, "#upload-form")

    # status updates arrive live
    make_ready(pending)
    assert render(view) =~ "Still Cooking"

    {:ok, _view, html} = live(log_in(build_conn(), viewer), ~p"/movies/#{ready.id}")
    assert html =~ ~s(phx-hook="HlsPlayer")
    assert html =~ "/stream/"
  end

  test "admin can upload through the page", %{conn: conn} do
    ctx = tenant_fixture()
    {:ok, view, _} = live(log_in(conn, ctx.admin), ~p"/movies")

    file =
      file_input(view, "#upload-form", :file, [
        %{name: "clip.mp4", content: File.read!(sample_video_path()), type: "video/mp4"}
      ])

    render_upload(file, "clip.mp4")

    html = view |> form("#upload-form", movie: %{title: "From The Browser"}) |> render_submit()
    assert html =~ "From The Browser"
    assert html =~ "transcoding has started"
  end

  test "users can't open another tenant's movie page", %{conn: conn} do
    a = tenant_fixture()
    b = tenant_fixture()
    movie = a.admin_scope |> movie_fixture() |> make_ready()

    assert {:error, {:live_redirect, %{to: "/movies"}}} =
             live(log_in(conn, b.admin), ~p"/movies/#{movie.id}")
  end
end
