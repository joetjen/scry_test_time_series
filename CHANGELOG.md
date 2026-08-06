# Changelog

## [Unreleased]

### Added

- Initial project scaffold: `mix.exs` (app `:scry_test_engine_time_series`, `{:scry_core, path: "../scry_core"}` and `{:scry_time_series, path: "../scry_time_series"}` local path dependencies until both are published to Hex), `.credo.exs`/`.formatter.exs`/`.tool-versions`.
- `ScryTestEngineTimeSeries.Conn`: the static, in-memory "connection" this engine reads from -- a plain `%{source_path => rows}` map, identical in shape to `ScryTestEngineCore.Conn` (not reused directly, since coupling one test-only package to another for a struct with no time-series-specific behavior would be an odd dependency).
- `ScryTestEngineTimeSeries`: a full `ScryCore.EngineBehaviour` implementation (`fetch/2`) backed entirely by `Conn`'s static data, returning `{:error, {:no_such_source, source}}` for an unknown source rather than raising.
- `test/scry_test_engine_time_series_test.exs`: the first real end-to-end integration test of `scry_time_series` as a genuinely separate package -- query text (using `LAST <duration>`) → `ScryTimeSeries.parse/1` → `%ScryCore.Query{}` → `ScryCore.Executor.run/3` → `ScryTestEngineTimeSeries` → real static rows. Covers `LAST` alone, `LAST` combined with a real `WHERE` and with `GROUP BY`/an aggregate, an explicit check that `LAST`'s presence or absence doesn't change execution results (confirms the "parsed, not yet consumed" scope documented in `scry_time_series`'s own README/CHANGELOG), and the unknown-source error path.
