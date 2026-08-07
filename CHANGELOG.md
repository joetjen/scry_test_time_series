# Changelog

## [Unreleased]

### Fixed

- `mix.lock`: `ichor` no longer resolves into this package's own dependency tree at all (regenerated after `scry_core`/`scry_time_series` moved `ichor` back to `only: [:dev, :test], runtime: false` for real -- confirmed via a from-scratch `rm -rf _build deps && mix deps.get`). This package never called anything `ichor`-specific itself; it only ever needed both packages' own compiled types, which no longer pull `ichor` in as a side effect.

### Added

- Initial project scaffold: `mix.exs` (app `:scry_test_engine_time_series`, `{:scry_core, path: "../scry_core"}` and `{:scry_time_series, path: "../scry_time_series"}` local path dependencies until both are published to Hex), `.credo.exs`/`.formatter.exs`/`.tool-versions`.
- `ScryTestEngineTimeSeries.Conn`: the static, in-memory "connection" this engine reads from -- a plain `%{source_path => rows}` map, identical in shape to `ScryTestEngineCore.Conn` (not reused directly, since coupling one test-only package to another for a struct with no time-series-specific behavior would be an odd dependency).
- `ScryTestEngineTimeSeries`: a full `ScryCore.EngineBehaviour` implementation (`fetch/2`) backed entirely by `Conn`'s static data, returning `{:error, {:no_such_source, source}}` for an unknown source rather than raising.
- `test/scry_test_engine_time_series_test.exs`: the first real end-to-end integration test of `scry_time_series` as a genuinely separate package -- query text (using `LAST <duration>`) → `ScryTimeSeries.parse/1` → `%ScryCore.Query{}` → `ScryCore.Executor.run/3` → `ScryTestEngineTimeSeries` → real static rows. Covers `LAST` alone, `LAST` combined with a real `WHERE` and with `GROUP BY`/an aggregate, an explicit check that `LAST`'s presence or absence doesn't change execution results (confirms the "parsed, not yet consumed" scope documented in `scry_time_series`'s own README/CHANGELOG), and the unknown-source error path.
- `ScryTestEngineTimeSeries.Seed` + `ScryTestEngineTimeSeries.Conn.seed/0`: a reasonably large, realistic dataset across two metric sources (`cpu_usage`/`http_requests`), sharing a real `host`/`region` dimension across both, available out of the box, alongside (not instead of) `Conn.new/1`'s own existing "supply your own data" path, which is completely unchanged. `test/seed_test.exs` covers a plain filter, `GROUP BY`/an aggregate spanning both metric sources' own shared dimension, and `LAST <duration>` parsing through the merged grammar against the seed data's own source (still not executed -- present or absent, the same rows come back, matching this package's own already-documented scope).
