# Load testing

`load_test.exs` is a standalone Elixir script (it installs Finch itself via `Mix.install`).

```sh
# Get a playback URL for a ready movie
curl -H "authorization: Bearer $TOKEN" http://localhost:4000/api/movies/$ID/playback

# Raw ceiling: C clients fetching segments back-to-back
elixir bench/load_test.exs throughput "$MASTER_URL" --concurrency 10,50,200 --duration 20

# Simulated players: fill a 12 s buffer, then fetch only as playback consumes it
elixir bench/load_test.exs viewers "$MASTER_URL" --steps 250,500,1000 --duration 60 --variant v1
```

`--variant v0` is 360p, `v1` is 720p. On Windows, pass `--server-pid <pid of the erl
process listening on :4000>` to see server CPU per stage.

Run the server in prod mode for meaningful numbers (dev mode adds code reloading and
debug logging). Use a high-entropy source (e.g. `testsrc2` plus `noise`), because a plain
test pattern compresses far below the configured bitrates.

## Results: 2026-11-26, single laptop

Setup: Intel i7-1255U (2 P-cores + 8 E-cores, 15 W), 32 GB RAM, NVMe SSD, Windows 11.
The server (`MIX_ENV=prod`, pool size 20) and the load generator ran **on the same
machine over loopback**, so they competed for the CPU. A 3-minute noisy 720p source gave
360p at about 0.9 Mbps and 720p at about 2.72 Mbps.

### Raw throughput

| Variant | Clients | Segments/s | Gbps | p50 latency | p99 latency | Server CPU |
|---|---|---|---|---|---|---|
| 720p | 1 | 49 | 0.80 | 17 ms | 43 ms | 1.4 cores |
| 720p | 50 | 152 | 2.50 | 318 ms | 510 ms | 2.5 cores |
| 720p | 500 | 150 | 2.47 | 3.3 s | 3.9 s | 2.8 cores |
| 360p | 50 | 565 | 3.05 | 85 ms | 147 ms | 4.6 cores |

Zero errors at any level.

### Simulated 720p viewers (12 s buffer, 60 s per step)

| Viewers | Delivered vs needed | Segment p50 / p99 | Startup p50 / p99 | Rebuffering |
|---|---|---|---|---|
| 250 | 0.75 / 0.68 Gbps | 34 ms / 176 ms | 61 ms / 241 ms | 0% |
| 500 | 1.45 / 1.36 Gbps | 77 ms / 3.8 s | 1.4 s / 4.1 s | 0% |
| 750 | 2.17 / 2.04 Gbps | 2.6 s / 5.6 s | 1.6 s / 4.9 s | 0% (buffer masking slow segments) |
| 1000 | 2.63 / 2.72 Gbps | 6.0 s / 7.3 s | 3.2 s / 6.5 s | 0% in 60 s, but under-delivering; stalls with time |
| 1250 | 2.56 / 3.40 Gbps | 7.6 s / 8.9 s | 4.6 s / 8.3 s | **7.2%, 1182/1250 stalled** |

### Takeaways

- On this laptop: about **500 concurrent 720p viewers comfortably**, with about 900 as the
  hard limit. 360p allows roughly 3x more (bandwidth-equivalent ~3,000), not measured
  with the viewer simulation.
- The ceiling is total machine CPU (server + load generator + Windows networking), not a
  single component: no errors, no DB pool exhaustion, no timeouts.
- On a real server, the NIC will usually bind first: a 1 Gbps link is about 330 viewers
  at 720p. Linux also lets the BEAM use zero-copy `sendfile`, which Windows can't.
