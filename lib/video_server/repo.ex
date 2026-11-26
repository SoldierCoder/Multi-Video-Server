defmodule VideoServer.Repo do
  use Ecto.Repo,
    otp_app: :video_server,
    adapter: Ecto.Adapters.Postgres
end
