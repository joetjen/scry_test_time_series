# scry_test_engine_time_series

A static, in-memory implementation of
[`scry_core`](https://github.com/joetjen/scry_core)'s
`ScryCore.EngineBehaviour` — for testing the composition/execution
pipeline (grammar → `ScryTimeSeries.Actions` → `%ScryCore.Query{}` →
`ScryCore.Executor`) end to end, through
[`scry_time_series`](https://github.com/joetjen/scry_time_series)'s
own merged grammar, without any real external data source. Not for
production use.

Named `scry_test_engine_time_series`, matching
`scry_test_engine_core`'s own naming convention
(`scry_test_engine_<kind>`) — the future `scry_time_series` package
this README's own predecessor anticipated before it existed.

Source: <https://github.com/joetjen/scry_test_engine_time_series>.
Specs live in the separate
[`scry`](https://github.com/joetjen/scry) repository; the behaviour
this implements lives in
[`scry_core`](https://github.com/joetjen/scry_core); the grammar
fragment this exercises lives in
[`scry_time_series`](https://github.com/joetjen/scry_time_series).
Implementation has not started yet.

## Installation

```elixir
def deps do
  [
    {:scry_test_engine_time_series, "~> 0.1.0", only: :test}
  ]
end
```

## Documentation

Documentation is generated with [ExDoc](https://github.com/elixir-lang/ex_doc):

- Released versions are published to [HexDocs](https://hexdocs.pm) once the
  package ships, at <https://hexdocs.pm/scry_test_engine_time_series>.
- Latest `main` is built and deployed automatically by
  [`.github/workflows/docs.yml`](.github/workflows/docs.yml) to
  [GitHub Pages](https://joetjen.github.io/scry_test_engine_time_series/) on every push to `main`.
