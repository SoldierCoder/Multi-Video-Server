# HLS load tester for Multi-Video-Server.
#
#   elixir bench/load_test.exs throughput <master_url> [--concurrency 10,50,200] [--duration 20] [--variant v1] [--server-pid PID]
#   elixir bench/load_test.exs viewers    <master_url> [--steps 100,500,1000]   [--duration 60] [--variant v1] [--buffer 12] [--server-pid PID]
#
# throughput: C clients fetch segments back-to-back as fast as possible (raw ceiling).
# viewers:    N simulated players. Each fills a buffer (default 12 s), then fetches segments
#             only as playback consumes them, like hls.js does. Rebuffering is recorded
#             whenever the playhead catches up with the downloaded content.
Mix.install([{:finch, "~> 0.20"}])

defmodule LoadTest do
  @finch LoadTest.Finch

  def main(argv) do
    {opts, args, _} =
      OptionParser.parse(argv,
        strict: [concurrency: :string, steps: :string, duration: :integer, variant: :string,
                 buffer: :integer, server_pid: :integer]
      )

    [mode, master_url] =
      case args do
        [m, u] when m in ["throughput", "viewers"] -> [m, u]
        _ -> raise "usage: elixir bench/load_test.exs throughput|viewers <master_url> [opts]"
      end

    levels =
      (opts[:concurrency] || opts[:steps] || if(mode == "throughput", do: "10,50,200", else: "100,500,1000"))
      |> String.split(",")
      |> Enum.map(&String.to_integer/1)

    max = Enum.max(levels)
    count = System.schedulers_online()

    {:ok, _} =
      Finch.start_link(
        name: @finch,
        pools: %{
          default: [
            size: div(max, count) + 16,
            count: count,
            # Phoenix's prod config binds IPv6 (::); on Windows that doesn't accept IPv4.
            conn_opts: [transport_opts: [inet6: true]]
          ]
        }
      )

    variant = opts[:variant] || "v1"
    base = String.replace_suffix(master_url, "master.m3u8", "")
    {bandwidth, segments} = load_playlists(master_url, base, variant)

    seg_total = segments |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    avg_bytes = probe_avg_segment_bytes(segments)
    bitrate_mbps = avg_bytes * 8 * length(segments) / seg_total / 1_000_000

    IO.puts("""
    variant #{variant}: #{length(segments)} segments, #{Float.round(seg_total, 1)} s,
      advertised peak #{Float.round(bandwidth / 1_000_000, 2)} Mbps, measured avg #{Float.round(bitrate_mbps, 2)} Mbps
    host: #{:erlang.system_info(:system_architecture)}, #{System.schedulers_online()} schedulers
    """)

    ctx = %{segments: List.to_tuple(segments), duration: opts[:duration] || if(mode == "throughput", do: 20, else: 60),
            buffer: opts[:buffer] || 12, server_pid: opts[:server_pid], bitrate_mbps: bitrate_mbps}

    for level <- levels do
      cpu0 = server_cpu(ctx.server_pid)
      t0 = System.monotonic_time(:millisecond)
      result = if mode == "throughput", do: throughput(ctx, level), else: viewers(ctx, level)
      wall = (System.monotonic_time(:millisecond) - t0) / 1000
      cpu1 = server_cpu(ctx.server_pid)
      report(mode, level, result, wall, cpu0, cpu1, ctx)
      Process.sleep(3_000)
    end
  end

  ## Playlists

  defp load_playlists(master_url, base, variant) do
    master = get!(master_url)

    bandwidth =
      master
      |> String.split("\n")
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.find_value(0, fn [inf, uri] ->
        if String.starts_with?(String.trim(uri), variant <> "/") do
          [_, bw] = Regex.run(~r/BANDWIDTH=(\d+)/, inf)
          String.to_integer(bw)
        end
      end)

    segments =
      get!(base <> variant <> "/index.m3u8")
      |> String.split("\n", trim: true)
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.flat_map(fn
        ["#EXTINF:" <> rest, uri] ->
          {dur, _} = Float.parse(rest)
          [{base <> variant <> "/" <> String.trim(uri), dur}]

        _ ->
          []
      end)

    {bandwidth, segments}
  end

  defp probe_avg_segment_bytes(segments) do
    sample = Enum.take(segments, 5)
    total = sample |> Enum.map(fn {url, _} -> fetch(url) |> elem(1) end) |> Enum.sum()
    total / length(sample)
  end

  defp get!(url) do
    {:ok, %Finch.Response{status: 200, body: body}} = Finch.build(:get, url) |> Finch.request(@finch)
    body
  end

  # Streams the body and counts bytes without keeping it in memory.
  # Returns {status, bytes, microseconds}.
  defp fetch(url) do
    t0 = System.monotonic_time(:microsecond)

    result =
      Finch.build(:get, url)
      |> Finch.stream(@finch, {0, 0}, fn
        {:status, s}, {_, b} -> {s, b}
        {:headers, _}, acc -> acc
        {:data, d}, {s, b} -> {s, b + byte_size(d)}
      end, receive_timeout: 60_000, pool_timeout: 60_000)

    us = System.monotonic_time(:microsecond) - t0

    case result do
      {:ok, {status, bytes}} -> {status, bytes, us}
      {:error, _} -> {:error, 0, us}
    end
  end

  ## Mode 1: raw throughput

  defp throughput(ctx, concurrency) do
    deadline = System.monotonic_time(:millisecond) + ctx.duration * 1000
    n = tuple_size(ctx.segments)

    1..concurrency
    |> Task.async_stream(
      fn _ -> throughput_loop(ctx.segments, n, deadline, :rand.uniform(n) - 1, []) end,
      max_concurrency: concurrency, timeout: :infinity, ordered: false
    )
    |> Enum.flat_map(fn {:ok, samples} -> samples end)
  end

  defp throughput_loop(segments, n, deadline, i, acc) do
    if System.monotonic_time(:millisecond) >= deadline do
      acc
    else
      {url, _} = elem(segments, rem(i, n))
      throughput_loop(segments, n, deadline, i + 1, [fetch(url) | acc])
    end
  end

  ## Mode 2: simulated viewers

  defp viewers(ctx, n) do
    deadline = System.monotonic_time(:millisecond) + ctx.duration * 1000

    1..n
    |> Task.async_stream(fn _ -> viewer(ctx, deadline) end,
      max_concurrency: n, timeout: :infinity, ordered: false)
    |> Enum.map(fn {:ok, v} -> v end)
  end

  # Players arrive spread over the first 6 s, start at a random point in the movie,
  # and loop the movie if they reach the end.
  defp viewer(ctx, deadline) do
    Process.sleep(:rand.uniform(6000))
    n = tuple_size(ctx.segments)
    joined = now()
    state = %{i: :rand.uniform(n) - 1, buffered: 0.0, t0: nil, stalled: 0.0, stalls: 0, samples: [],
              startup: nil, joined: joined}

    viewer_loop(ctx, n, deadline, state)
  end

  defp viewer_loop(ctx, n, deadline, st) do
    if System.monotonic_time(:millisecond) >= deadline do
      st
    else
      st = account_stall(st)
      playhead = if st.t0, do: now() - st.t0 - st.stalled, else: 0.0
      ahead = st.buffered - playhead

      if st.t0 && ahead >= ctx.buffer do
        # Buffer full: wait until there's room for one more segment.
        Process.sleep(max(round((ahead - ctx.buffer) * 1000) + 50, 50))
        viewer_loop(ctx, n, deadline, st)
      else
        {url, dur} = elem(ctx.segments, rem(st.i, n))
        sample = fetch(url)
        st = %{st | i: st.i + 1, samples: [sample | st.samples]}

        st =
          case sample do
            {200, _, _} ->
              st = %{st | buffered: st.buffered + dur}
              # Playback starts once the first segment is in.
              if st.t0, do: st, else: %{st | t0: now(), startup: now() - st.joined}

            _ ->
              st
          end

        viewer_loop(ctx, n, deadline, st)
      end
    end
  end

  # If the playhead ran past the downloaded content, playback was stalled for that long.
  defp account_stall(%{t0: nil} = st), do: st

  defp account_stall(st) do
    overrun = now() - st.t0 - st.stalled - st.buffered

    if overrun > 0.05,
      do: %{st | stalled: st.stalled + overrun, stalls: st.stalls + 1},
      else: st
  end

  defp now, do: System.monotonic_time(:microsecond) / 1_000_000

  ## Reporting

  defp report("throughput", c, samples, wall, cpu0, cpu1, _ctx) do
    {ok, bytes, lat, errors} = summarize(samples)

    IO.puts(
      "concurrency #{pad(c, 5)} | #{pad(round(ok / wall), 6)} seg/s | #{fmt(bytes * 8 / wall / 1.0e9, 2)} Gbps" <>
        " | latency p50 #{ms(pct(lat, 50))} p99 #{ms(pct(lat, 99))} | errors #{errors}" <> cpu(cpu0, cpu1, wall)
    )
  end

  defp report("viewers", n, viewers, wall, cpu0, cpu1, ctx) do
    {ok, bytes, lat, errors} = viewers |> Enum.flat_map(& &1.samples) |> summarize()
    started = Enum.filter(viewers, & &1.t0)
    watch = Enum.map(started, fn v -> now() - v.t0 end) |> Enum.sum()
    stalled = Enum.map(started, & &1.stalled) |> Enum.sum()
    stalled_viewers = Enum.count(started, &(&1.stalls > 0))
    startups = started |> Enum.map(&round(&1.startup * 1_000_000)) |> Enum.sort()
    needed = n * ctx.bitrate_mbps / 1000

    IO.puts(
      "viewers #{pad(n, 5)} | #{fmt(bytes * 8 / wall / 1.0e9, 2)} Gbps (steady need #{fmt(needed, 2)})" <>
        " | seg p50 #{ms(pct(lat, 50))} p99 #{ms(pct(lat, 99))} max #{ms(List.last(lat) || 0)}" <>
        " | startup p50 #{ms(pct(startups, 50))} p99 #{ms(pct(startups, 99))}" <>
        " | rebuffer #{fmt(100 * stalled / max(watch, 1.0e-9), 2)}% (#{stalled_viewers}/#{n} viewers stalled)" <>
        " | not started #{n - length(started)} | errors #{errors} | segs #{ok}" <> cpu(cpu0, cpu1, wall)
    )
  end

  defp summarize(samples) do
    ok = Enum.filter(samples, &match?({200, _, _}, &1))
    lat = ok |> Enum.map(&elem(&1, 2)) |> Enum.sort()
    {length(ok), ok |> Enum.map(&elem(&1, 1)) |> Enum.sum(), lat, length(samples) - length(ok)}
  end

  defp pct([], _), do: 0
  defp pct(sorted, p), do: Enum.at(sorted, min(length(sorted) - 1, floor(length(sorted) * p / 100)))

  defp ms(us), do: "#{round(us / 1000)}ms"
  defp fmt(x, d), do: :erlang.float_to_binary(x / 1, decimals: d)
  defp pad(x, w), do: x |> to_string() |> String.pad_leading(w)

  # Server CPU as "% of one core" via PowerShell (Windows) — omitted if no --server-pid.
  defp server_cpu(nil), do: nil

  defp server_cpu(pid) do
    {out, 0} = System.cmd("powershell", ["-NoProfile", "-Command", "(Get-Process -Id #{pid}).CPU"])
    out |> String.trim() |> String.replace(",", ".") |> Float.parse() |> elem(0)
  end

  defp cpu(nil, _, _), do: ""
  defp cpu(a, b, wall), do: " | server CPU #{round((b - a) / wall * 100)}% of a core"
end

LoadTest.main(System.argv())
