# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :video_server,
  ecto_repos: [VideoServer.Repo],
  generators: [timestamp_type: :utc_datetime]

# Where uploaded sources and HLS output live: <media_root>/<tenant_id>/<movie_id>/...
config :video_server, :media_root, Path.expand("../priv/media", __DIR__)

# HLS renditions produced by the transcoder (height, video bitrate, audio bitrate)
config :video_server, :renditions, [
  %{height: 360, video_bitrate: "800k", audio_bitrate: "96k"},
  %{height: 720, video_bitrate: "2800k", audio_bitrate: "128k"}
]

# Playback URLs are signed and expire after this many seconds
config :video_server, :playback_token_max_age, 6 * 60 * 60

config :video_server, Oban,
  repo: VideoServer.Repo,
  queues: [transcode: 2],
  plugins: [Oban.Plugins.Pruner]

# Configure the endpoint
config :video_server, VideoServerWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: VideoServerWeb.ErrorHTML, json: VideoServerWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: VideoServer.PubSub,
  live_view: [signing_salt: "zGCpFNtB"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  video_server: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  video_server: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# No colocated assets import from assets/node_modules, so the Windows symlink is not needed
config :phoenix_live_view, :colocated_assets, disable_symlink_warning: true

# Video containers the mime library does not know by default (needed for LiveView upload filters)
config :mime, :types, %{
  "video/x-matroska" => ["mkv"],
  "video/x-m4v" => ["m4v"]
}

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
