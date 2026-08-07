# scry_test_engine_time_series

A static, in-memory implementation of
[`scry_core`](https://github.com/joetjen/scry_core)'s
`ScryCore.EngineBehaviour` — for testing the composition/execution
pipeline (grammar → `ScryTimeSeries.Actions` → `%ScryCore.Query{}` →
`ScryTimeSeries.Executor`/`ScryCore.Executor`) end to end, through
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

`ScryCore.EngineBehaviour.fetch/2` never sees `LAST` at all -- it's
`ScryTimeSeries.Executor.run/5` (not `ScryCore.Executor.run/4` used
directly) that lowers `LAST` into an ordinary predicate before this
engine's own `fetch/2` is ever called, so `LAST` genuinely filters
rows through this engine, the same way it would through any real
adapter's own `fetch/2`. See `ScryTimeSeries.Executor`'s own moduledoc
for the full mechanics -- including a real data-typing requirement
(a source's own timestamp field needs to already be a real
`DateTime`/`NaiveDateTime`, not a raw string) that this package's own
`Seed` module now follows.

## Usage

```elixir
conn =
  ScryTestEngineTimeSeries.Conn.new(%{
    ["metrics"] => [%{"value" => 42, "timestamp" => ~U[2026-01-01 00:00:00Z]}]
  })

{:ok, query} = ScryTimeSeries.parse(~s(SELECT metrics LAST 5m OF timestamp { value }))

{:ok, cursor} =
  ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn, %{}, ~U[2026-01-01 00:02:00Z])

rows = ScryCore.Cursor.to_list(cursor)
# rows == [%{"value" => 42}]
```

`ScryTimeSeries.Executor.run/5` returns a lazy `ScryCore.Cursor.t()`
now, not a materialized list -- see `scry_core`'s own `ScryCore.Cursor`
moduledoc for the full pull-based API.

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

{:ok, cursor} = ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn)
rows = ScryCore.Cursor.to_list(cursor)
```

### `mix scry.query` -- try a query from the command line

Runs a query against `Conn.seed/0`'s own dataset (through
`ScryTimeSeries.parse/1`/`ScryTimeSeries.Executor.run/5`, the merged
grammar -- `LAST` parses *and* actually filters rows) and prints the
resulting rows, without writing any Elixir code first:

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

### `mix scry.bench` -- benchmark `ScryTimeSeries.Executor`'s real speed and memory

Generates a real SQLite database and reports real timing and memory
numbers for `ScryTimeSeries.Executor.run/5` against `LAST 5m OF
timestamp` actually filtering rows, a flat aggregate over the whole
table, and a low-cardinality `GROUP BY host` -- the sibling of
`scry_test_engine_core`'s own `mix scry.bench`, adapted to this
package's own time-series shape. For each query: rows actually scanned
vs. rows returned, duration (avg/min/median/max/stddev across several
timed iterations, plus total), throughput (rows/sec, µs/row), and
memory (an *immediate* delta and a *settled* delta after an explicit
GC), plus a summary table across every query at the end:

```console
$ mix scry.bench
$ mix scry.bench --rows 1000000
$ mix scry.bench --rows 1000000 --iterations 10
```

`mix help scry.bench` has the full usage, including exactly what each
reported number means.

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
