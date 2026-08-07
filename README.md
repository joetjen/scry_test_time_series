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

`ScryCore.EngineBehaviour.fetch/2` never sees the query, so `LAST
<duration>` is parsed into `query.variant.select_ep1a` but not
consumed by this engine (or by `ScryCore.Executor`, by design) --
every query still executes correctly, `LAST` present or absent, over
the same static rows. See `ScryTestEngineTimeSeries`'s own moduledoc
for the full reasoning.

## Usage

```elixir
conn =
  ScryTestEngineTimeSeries.Conn.new(%{
    ["metrics"] => [%{"value" => 42}]
  })

{:ok, query} = ScryTimeSeries.parse(~s(SELECT metrics LAST 5m { value }))
{:ok, rows} = ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn)
# rows == [%{"value" => 42}]
```

### Prefilled seed data

`Conn.seed/0` gives you a realistic dataset -- two metric sources,
`cpu_usage`/`http_requests`, sharing a real `host`/`region` dimension
across both -- instead of an empty connection, for exploring or
testing without hand-authoring your own fixture rows first.
`ScryTestEngineTimeSeries.Seed`'s own moduledoc documents the exact
shape.

```elixir
conn = ScryTestEngineTimeSeries.Conn.seed()

{:ok, query} =
  ScryTimeSeries.parse("SELECT http_requests GROUP BY host { host, avg_ms: avg(duration_ms) }")

{:ok, rows} = ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn)
```

### `mix scry.query` -- try a query from the command line

Runs a query against `Conn.seed/0`'s own dataset (through
`ScryTimeSeries.parse/1`, the merged grammar -- `LAST <duration>`
parses too) and prints the resulting rows, without writing any Elixir
code first:

```console
$ mix scry.query 'SELECT cpu_usage WHERE host = "web-1" { value }'
$ mix scry.query --file path/to/query.scry
```

`mix help scry.query` has the full usage.

### `mix scry.iex` -- an interactive, `iex`-like query prompt

```console
$ mix scry.iex
scry> SELECT cpu_usage
...>   WHERE host = "web-1"
...>   { value }
[%{"value" => 45.2}, ...]
scry>
```

A query only runs once it parses -- pressing Enter mid-query keeps the
prompt open (`...>`) for the next line, rather than erroring
immediately. Ctrl+D exits.

For Up/Down arrow-key history (recalling and re-running a previous
query), run it as `iex -S mix scry.iex` instead -- plain `mix scry.iex`
prints a reminder of this at startup. `mix help scry.iex` has the full
usage, including why (OTP's own interactive-shell line editing, not
something this task implements itself).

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
