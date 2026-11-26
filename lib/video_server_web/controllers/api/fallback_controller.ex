defmodule VideoServerWeb.Api.FallbackController do
  use VideoServerWeb, :controller

  def call(conn, {:error, %Ecto.Changeset{} = cs}) do
    conn |> put_status(:unprocessable_entity) |> json(%{errors: errors(cs)})
  end

  def call(conn, {:error, _step, %Ecto.Changeset{} = cs, _}), do: call(conn, {:error, cs})

  def call(conn, {:error, :not_found}),
    do: conn |> put_status(:not_found) |> json(%{error: "not found"})

  def call(conn, {:error, :forbidden}),
    do: conn |> put_status(:forbidden) |> json(%{error: "forbidden"})

  def call(conn, {:error, :invalid_credentials}),
    do: conn |> put_status(:unauthorized) |> json(%{error: "invalid credentials"})

  def call(conn, {:error, :unsupported_format}) do
    exts = Enum.join(VideoServer.Media.Storage.allowed_extensions(), ", ")

    conn
    |> put_status(:unsupported_media_type)
    |> json(%{error: "unsupported format; use #{exts}"})
  end

  def call(conn, {:error, :missing_file}),
    do: conn |> put_status(:bad_request) |> json(%{error: "multipart field 'file' is required"})

  def call(conn, {:error, :not_playable}),
    do: conn |> put_status(:conflict) |> json(%{error: "movie is not ready"})

  def errors(cs) do
    Ecto.Changeset.traverse_errors(cs, fn {msg, opts} ->
      Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
