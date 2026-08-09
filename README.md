# scry_test_time_series

Shared test/benchmark fixtures for
[`scry_time_series`](https://github.com/joetjen/scry_time_series):
one seed dataset (`Scry.Test.TimeSeries.Seed`), servable through three
real `Scry.Core.EngineBehaviour` backends via `Scry.Test.TimeSeries.Conn`:

- `Conn.in_memory/1` → [`scry_engine_inmemory`](https://github.com/joetjen/scry_engine_inmemory)'s `Scry.Engine.InMemory` (no pushdown at all)
- `Conn.ets/1` → [`scry_engine_ets`](https://github.com/joetjen/scry_engine_ets)'s `Scry.Engine.ETS` (no keys declared for this dataset -- see below)
- `Conn.sqlite/1` → plain [`scry_engine_exqlite`](https://github.com/joetjen/scry_engine_exqlite)'s `Scry.Engine.Exqlite`, over a `timestamp` column seeded as a Unix epoch (microseconds) integer

Plus `scry_core`'s own `mix scry.query`/`mix scry.iex` (configured
here to use `Scry.TimeSeries`'s own grammar/executor and the three
constructors above) and this package's own `mix scry.bench`, for
exercising them. Not for production use.

Named `scry_test_time_series`, not `scry_engine_..._<driver>`, to keep
this class of package visually distinct from a real adapter at a
glance -- the naming convention is `scry_test_<kind>`; mirrors
[`scry_test_core`](https://github.com/joetjen/scry_test_core)'s own
identical shape, built for a real kind instead of core's degenerate
one.

`Scry.Core.EngineBehaviour.execute/3` never sees `LAST` at all -- it's
`Scry.TimeSeries.Executor.run/5` (not `Scry.Core.Executor.run/4` used
directly) that lowers `LAST` into an ordinary predicate before any
engine's own `execute/3` is ever called, so `LAST` genuinely filters
rows through every one of these three engines, the same way it would
through any real adapter's own `execute/3`. See `Scry.TimeSeries.Executor`'s
own moduledoc for the full mechanics -- including a real data-typing
requirement (a source's own timestamp field needs to already be a real
`DateTime`/`NaiveDateTime`, not a raw string) that `Scry.Test.
TimeSeries.Seed` follows, and that `Conn.sqlite/1`'s own epoch-integer
seeding, paired with `Scry.Engine.Exqlite.WhereTranslator`'s matching
`DateTime`-literal encoding, exists specifically to preserve across
SQLite's own lack of a native timestamp type.

Source: <https://github.com/joetjen/scry_test_time_series>. Specs live
in the separate [`scry`](https://github.com/joetjen/scry) repository;
the behaviour every backend implements lives in
[`scry_core`](https://github.com/joetjen/scry_core); the grammar
fragment this exercises lives in
[`scry_time_series`](https://github.com/joetjen/scry_time_series).

## Usage

```elixir
{engine, conn} =
  Scry.Test.TimeSeries.Conn.in_memory(%{
    ["metrics"] => [%{"value" => 42, "timestamp" => ~U[2026-01-01 00:00:00Z]}]
  })

{:ok, query} = Scry.TimeSeries.parse(~s(SELECT metrics LAST 5m OF timestamp { value }))

{:ok, cursor} =
  Scry.TimeSeries.Executor.run(query, engine, conn, %{}, ~U[2026-01-01 00:02:00Z])

rows = Scry.Core.Cursor.to_list(cursor)
# rows == [%{"value" => 42}]
```

Swap `in_memory/1` for `ets/1` or `sqlite/1` above to run the exact
same query against a different backend -- no other code changes.
`Scry.TimeSeries.Executor.run/5` returns a lazy `Scry.Core.Cursor.t()`,
not a materialized list -- see `scry_core`'s own `Scry.Core.Cursor`
moduledoc for the full pull-based API.

### Prefilled seed data

Every `Conn` constructor defaults to `Scry.Test.TimeSeries.Seed`'s own
realistic dataset -- two metric sources, `cpu_usage`/`http_requests`,
sharing a real `host`/`region` dimension across both -- instead of an
empty connection, for exploring or testing without hand-authoring your
own fixture rows first. `Scry.Test.TimeSeries.Seed`'s own moduledoc
documents the exact shape.

```elixir
{engine, conn} = Scry.Test.TimeSeries.Conn.in_memory()

{:ok, query} =
  Scry.TimeSeries.parse("SELECT http_requests GROUP BY host { host, avg_ms: avg(duration_ms) }")

{:ok, cursor} = Scry.TimeSeries.Executor.run(query, engine, conn)
rows = Scry.Core.Cursor.to_list(cursor)
```

### `mix scry.query`/`mix scry.iex` -- try a query from the command line

Both tasks live in `scry_core` itself now (a generic, config-driven
pair any project depending on `scry_core` gets for free -- see that
package's own README/`Scry.Core.QueryTool` moduledoc for the full
config shape). This package's own `config/config.exs` points them at
`Scry.TimeSeries.parse/1`/`Scry.TimeSeries.Executor.run/5` (not the
default `Scry.Core`/`Scry.Core.Executor` pair -- `LAST` means nothing
to the default executor) and registers its own three `Scry.Test.
TimeSeries.Conn` constructors as named backends, so from inside this
repo both tasks work exactly as before the move -- same names, same
flags, same output, `LAST` parsing *and* actually filtering rows:

```console
$ mix scry.query 'SELECT cpu_usage WHERE host = "web-1" { value }'
$ mix scry.query --file path/to/query.scry
$ mix scry.query --backend sqlite 'SELECT cpu_usage LAST 5m OF timestamp { host, value }'
```

```console
$ mix scry.iex
scry> SELECT cpu_usage
...>   WHERE host = "web-1"
...>   { value }
[%{"value" => 45.2}, ...]
scry>
```

`--backend` picks `in_memory` (the default), `ets`, or `sqlite` --
same seed data either way, only *how* the answer is produced changes.
For `mix scry.iex`: a query only runs once it parses -- pressing Enter
mid-query keeps the prompt open (`...>`) for the next line, rather
than erroring immediately; Ctrl+D exits; for Up/Down arrow-key history
(recalling and re-running a previous query), run it as `iex -S mix
scry.iex` instead -- plain `mix scry.iex` prints a reminder of this at
startup. `mix help scry.query`/`mix help scry.iex` have the full usage.

### `mix scry.bench` -- benchmark `Scry.TimeSeries.Executor`'s real speed and memory

Generates a real SQLite database and runs `LAST 5m OF timestamp`
actually filtering rows, a flat aggregate over the whole table, and a
low-cardinality `GROUP BY host` three ways side by side: `raw sql`
(the equivalent query issued directly against the connection via
`Exqlite.Sqlite3`, bypassing Scry entirely -- the baseline), `sqlite`
(the same query as Scry query text, through `Scry.TimeSeries.
Executor.run/5` and plain `Scry.Engine.Exqlite` -- real `execute/3` SQL
compilation, including the `LAST`-lowered `DateTime` comparison,
included -- answers "what does going through Scry actually cost"),
and, with `--compare-ets`, `ets` (the same query again
against a comparably-sized `Scry.Engine.ETS` dataset). For each
query/backend: rows returned, duration (avg/min/median/max/stddev
across several timed iterations, plus total), and memory (an
*immediate* delta and a *settled* delta after an explicit GC):

```console
$ mix scry.bench
$ mix scry.bench --rows 1000000
$ mix scry.bench --rows 1000000 --iterations 10
$ mix scry.bench --compare-ets
$ mix scry.bench --yes
```

At the default scale this can take several minutes and uses real
CPU/memory/disk, so the task asks for confirmation before doing any of
that work; `--yes` (or `-y`) skips the prompt for scripted use. Once
confirmed, it never goes silent: database generation prints its own
progress in place as rows are written, and every benchmarked query
prints a line as each warmup/timed run starts and finishes. Results
print as a boxed summary table, followed by a "Scry overhead" table
converting the raw `raw sql` vs. `sqlite` durations into a plain
"N.NNx" reading per query -- and, with `--compare-ets`, a second
comparison table for `sqlite` vs. `ets`.

`--compare-ets` additionally generates a comparably-sized `Scry.Engine.
ETS` dataset and runs every query against it too -- off by default.
`mix help scry.bench` has the full usage, including exactly what each
reported number means.

## Installation

```elixir
def deps do
  [
    {:scry_test_time_series, "~> 0.1.0", only: :test}
  ]
end
```

## Documentation

Documentation is generated with [ExDoc](https://github.com/elixir-lang/ex_doc):

- Released versions are published to [HexDocs](https://hexdocs.pm) once the
  package ships, at <https://hexdocs.pm/scry_test_time_series>.
- Latest `main` is built and deployed automatically by
  [`.github/workflows/docs.yml`](.github/workflows/docs.yml) to
  [GitHub Pages](https://joetjen.github.io/scry_test_time_series/) on every push to `main`.
