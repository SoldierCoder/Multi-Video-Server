defmodule VideoServer.TenancyTest do
  use VideoServer.DataCase, async: true
  use Oban.Testing, repo: VideoServer.Repo

  import VideoServer.Fixtures
  alias VideoServer.{Accounts, Catalog, Tenants}
  alias VideoServer.Accounts.Scope
  alias VideoServer.Media.{Storage, TranscodeWorker}

  describe "tenants" do
    test "creating a tenant creates its admin" do
      %{tenant: t, admin: admin} = tenant_fixture(%{"slug" => "Acme-Films"})
      assert t.slug == "acme-films"
      assert admin.role == "admin"
      assert admin.tenant_id == t.id
      assert admin.password == nil
      assert admin.hashed_password =~ "pbkdf2"
    end

    test "slugs are unique and validated" do
      tenant_fixture(%{"slug" => "dupe"})

      assert {:error, :tenant, cs, _} =
               Tenants.create_tenant_with_admin(%{"name" => "x", "slug" => "dupe"})

      assert "has already been taken" in errors_on(cs).slug

      assert {:error, :tenant, cs, _} =
               Tenants.create_tenant_with_admin(%{"name" => "x", "slug" => "Bad Slug!"})

      assert errors_on(cs).slug != []
    end

    test "a bad admin rolls the whole tenant back" do
      assert {:error, :admin, _, _} =
               Tenants.create_tenant_with_admin(%{
                 "name" => "x",
                 "slug" => "rollback",
                 "admin_email" => "nope",
                 "admin_password" => "short"
               })

      refute Tenants.get_tenant_by_slug("rollback")
    end
  end

  describe "authentication" do
    test "the same email can exist in two tenants with separate credentials" do
      a = tenant_fixture(%{"admin_email" => "same@example.com"})

      b =
        tenant_fixture(%{
          "admin_email" => "same@example.com",
          "admin_password" => "another long password"
        })

      assert {:ok, user} = Accounts.authenticate(a.tenant.slug, "same@example.com", password())
      assert user.tenant_id == a.tenant.id
      assert {:error, _} = Accounts.authenticate(b.tenant.slug, "same@example.com", password())

      assert {:ok, user} =
               Accounts.authenticate(b.tenant.slug, "same@example.com", "another long password")

      assert user.tenant_id == b.tenant.id
    end

    test "wrong tenant, email or password are all rejected" do
      %{tenant: t, admin: admin} = tenant_fixture()

      assert {:error, :invalid_credentials} =
               Accounts.authenticate("missing", admin.email, password())

      assert {:error, :invalid_credentials} =
               Accounts.authenticate(t.slug, "who@example.com", password())

      assert {:error, :invalid_credentials} =
               Accounts.authenticate(t.slug, admin.email, "wrong password!!")

      assert {:error, :invalid_credentials} = Accounts.authenticate(nil, nil, nil)
    end

    test "api tokens round-trip and garbage is rejected" do
      %{admin: admin} = tenant_fixture()
      assert {:ok, user} = admin |> Accounts.generate_api_token() |> Accounts.verify_api_token()
      assert user.id == admin.id
      assert user.tenant.id == admin.tenant_id
      assert {:error, :invalid_token} = Accounts.verify_api_token("garbage")
    end

    test "only admins can add users" do
      ctx = tenant_fixture()
      viewer = viewer_fixture(ctx)

      assert {:error, :forbidden} =
               Accounts.create_user(Scope.for_user(viewer), %{
                 "email" => "x@y.z",
                 "password" => password()
               })

      assert {:ok, u} =
               Accounts.create_user(ctx.admin_scope, %{
                 "email" => "x@y.z",
                 "password" => password()
               })

      assert u.tenant_id == ctx.tenant.id
    end
  end

  defp tenant_dirs(%{tenant: t}),
    do: Path.join([Storage.root(), t.id, "*"]) |> Path.wildcard() |> Enum.sort()

  describe "catalog isolation" do
    setup do
      a = tenant_fixture()
      b = tenant_fixture()
      %{a: a, b: b, movie: movie_fixture(a.admin_scope, %{"title" => "A's film"})}
    end

    test "upload stores the source under the tenant and enqueues transcoding", %{
      a: a,
      movie: movie
    } do
      assert movie.status == "pending"
      assert movie.tenant_id == a.tenant.id
      assert File.exists?(Storage.source_path(movie))
      assert Storage.source_path(movie) =~ a.tenant.id
      assert_enqueued(worker: TranscodeWorker, args: %{movie_id: movie.id})
    end

    test "another tenant can neither list nor fetch it", %{b: b, movie: movie} do
      assert Catalog.list_movies(b.admin_scope) == []
      assert {:error, :not_found} = Catalog.get_movie(b.admin_scope, movie.id)
    end

    test "another tenant's admin cannot update or delete it", %{b: b, movie: movie} do
      assert {:error, :forbidden} =
               Catalog.update_movie(b.admin_scope, movie, %{"title" => "pwned"})

      assert {:error, :forbidden} = Catalog.delete_movie(b.admin_scope, movie)
    end

    test "viewers only see ready movies and cannot upload", %{a: a, movie: movie} do
      viewer = Scope.for_user(viewer_fixture(a))
      assert Catalog.list_movies(viewer) == []
      assert {:error, :not_found} = Catalog.get_movie(viewer, movie.id)

      assert {:error, :forbidden} =
               Catalog.create_movie(viewer, %{"title" => "x"}, upload_fixture())

      make_ready(movie)
      assert [%{id: id}] = Catalog.list_movies(viewer)
      assert id == movie.id
    end

    test "bad ids and unsupported files are handled", %{a: a} do
      assert {:error, :not_found} = Catalog.get_movie(a.admin_scope, "not-a-uuid")

      assert {:error, :unsupported_format} =
               Catalog.create_movie(a.admin_scope, %{"title" => "x"}, upload_fixture("evil.exe"))

      # The failed upload left no row behind
      assert length(Catalog.list_movies(a.admin_scope)) == 1
    end

    test "invalid metadata is rejected before any file is written", %{a: a} do
      before = tenant_dirs(a)

      assert {:error, %Ecto.Changeset{}} =
               Catalog.create_movie(a.admin_scope, %{"title" => ""}, upload_fixture())

      assert tenant_dirs(a) == before
    end

    test "a failed copy leaves neither a row nor a directory", %{a: a} do
      before = tenant_dirs(a)

      missing = %{
        path: Path.join(System.tmp_dir!(), "gone-#{System.unique_integer()}.mp4"),
        filename: "m.mp4"
      }

      assert {:error, :enoent} = Catalog.create_movie(a.admin_scope, %{"title" => "x"}, missing)
      assert tenant_dirs(a) == before
      assert length(Catalog.list_movies(a.admin_scope)) == 1
    end

    test "delete removes the files", %{a: a, movie: movie} do
      dir = Storage.movie_dir(movie)
      assert {:ok, _} = Catalog.delete_movie(a.admin_scope, movie)
      refute File.exists?(dir)
    end
  end
end
