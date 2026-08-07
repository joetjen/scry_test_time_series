defmodule Mix.Tasks.Scry.Bench do
  @shortdoc "Benchmarks Scry.TimeSeries.Executor's speed and memory against real engines at scale"

  @moduledoc """
  Generates a real SQLite database (`metrics`) and reports real timing
  and memory numbers for `Scry.TimeSeries.Executor.run/5` against a
  handful of representative queries -- `LAST <duration> OF <field>`
  actually filtering rows, a flat aggregate over the whole table, and a
  low-cardinality `GROUP BY host` -- served through `Scry.Test.
  TimeSeries.SqliteEngine`, a thin `DateTime`-decoding wrapper around
  `Scry.Engine.Exqlite` (the real adapter package: `fetch/3` `WHERE`-
  clause pushdown, batched `multi_step/3` fetching, a connection
  opened once and reused across every query) rather than an ad-hoc
  engine module duplicated inside this task. This is the sibling of
  `scry_test_core`'s own `mix scry.bench` (its own moduledoc has the
  full "why a real embedded database, not a scratch script" reasoning),
  adapted to this package's own time-series shape.

      $ mix scry.bench
      $ mix scry.bench --rows 1000000
      $ mix scry.bench --rows 1000000 --iterations 10
      $ mix scry.bench --compare-ets

  `--rows` (default 10,000,000) controls the generated scale, spread
  across a fixed set of hosts, one row per (simulated) minute.
  `--iterations` (default 3) controls how many *timed* runs each query
  gets, on top of one untimed warmup run (primes the OS-level file-page
  cache so the first timed iteration isn't penalized for a cold-cache
  disk read the rest won't pay). The database is generated fresh into a
  tmp file on every run (deleted again once the run completes) --
  regeneration at the default scale takes a while; a smaller `--rows`
  trades that for a quicker, less realistic run.

  `--compare-ets` additionally generates a comparably-sized `Scry.
  Engine.ETS` dataset (the same rows, loaded into a real ETS table
  during the same generation pass -- storing `timestamp` as a real
  `DateTime.t()` natively, no decoding wrapper needed the way SQLite's
  own TEXT storage does) and runs every query against it too, printed
  side by side with the SQLite numbers. Off by default, same reasoning
  as `scry_test_core`'s own identical flag: it roughly doubles both
  generation time and peak memory, and this dataset has no field
  unique per row (`Scry.Test.TimeSeries.Seed.keys/0`'s own moduledoc
  has the reasoning), so `Scry.Engine.ETS`'s own `fetch/3` never
  actually gets to push anything down here either way -- this comparison
  is about ETS-native term storage vs. SQLite for the same queries, not
  about a key-lookup win.

  `Scry.Test.TimeSeries.Conn.in_memory/1` is deliberately never part of
  this comparison at benchmark scale, same reasoning as `scry_test_core`'s
  own bench task: loading `--rows` rows into a plain Elixir list is
  exactly the "read everything into memory and scan it by hand" behavior
  this whole engine-pushdown architecture exists to get away from.

  ## What's reported, per query

  - **Rows returned** -- the output row count. `GROUP BY` returns far
    fewer rows than it reads; `LAST`'s own trailing window returns at
    most a handful. Unlike the very first version of this task, "rows
    scanned" is no longer reported: it depended on a
    `:counters`-instrumented ad-hoc engine, an instrumentation hook
    real adapter packages don't expose -- duration and memory already
    answer "did this help" without it.
  - **Duration** -- average, min, median, max, and standard deviation
    across the timed iterations, plus the total across all of them.
  - **Memory** -- the same *immediate* (right after the call returns,
    including not-yet-reclaimed garbage) vs. *settled* (after an
    explicit `:erlang.garbage_collect/0` -- what's actually still
    retained) distinction the memory-only version of this task always
    reported.

  A summary table across every query (and backend, with `--compare-ets`)
  runs at the end for an at-a-glance comparison, followed by the
  benchmark's own total wall-clock time (database/table generation
  included).
  """

  use Mix.Task

  @default_rows 10_000_000
  @default_iterations 3
  @batch_size 10_000
  @hosts ~w(host-1 host-2 host-3 host-4 host-5)

  @impl Mix.Task
  def run(argv) do
    Mix.Task.run("app.start")

    {switches, _args} =
      OptionParser.parse!(argv,
        strict: [rows: :integer, iterations: :integer, compare_ets: :boolean]
      )

    row_count = switches[:rows] || @default_rows
    iterations = switches[:iterations] || @default_iterations
    compare_ets? = switches[:compare_ets] || false

    db_path = Path.join(System.tmp_dir!(), "scry_test_time_series_bench.db")
    File.rm(db_path)

    {run_us, _} =
      :timer.tc(fn ->
        base_time = ~U[2026-01-01 00:00:00Z]
        # `now` matches the *last* generated row's own timestamp exactly,
        # so `LAST 5m OF timestamp` has a real, small, non-empty
        # trailing window to filter down to.
        now = DateTime.add(base_time, row_count * 60, :second)

        IO.write("Generating #{format_int(row_count)} metric rows...")

        {gen_us, {sqlite_conn, ets_conn}} =
          :timer.tc(fn -> generate(db_path, row_count, base_time, compare_ets?) end)

        IO.puts(" done in #{format_duration(gen_us)}.")

        try do
          backend_label = if compare_ets?, do: " per query/backend", else: " per query"

          IO.puts(
            "\n#{format_int(row_count)} rows across #{length(@hosts)} hosts -- " <>
              "#{iterations} timed iterations (+1 untimed warmup)#{backend_label}, through " <>
              "Scry.TimeSeries.Executor.run/5\n"
          )

          queries = [
            {"LAST 5m", "LAST 5m OF timestamp (a real, non-adversarial trailing-window filter)",
             "SELECT metrics LAST 5m OF timestamp { host, value }"},
            {"avg(value), no GROUP BY",
             "no LIMIT, flat avg(value) over the whole table (O(1) groups)",
             "SELECT metrics { a: avg(value) }"},
            {"GROUP BY host",
             "GROUP BY host (#{length(@hosts)} distinct groups) -- count + avg(value)",
             "SELECT metrics GROUP BY host { host, n: count(value), a: avg(value) }"}
          ]

          backends =
            [{"sqlite", Scry.Test.TimeSeries.SqliteEngine, sqlite_conn}] ++
              if(compare_ets?, do: [{"ets", Scry.Engine.ETS, ets_conn}], else: [])

          results =
            for {short_label, label, query_text} <- queries,
                {backend_name, engine, conn} <- backends do
              full_short_label =
                if compare_ets?, do: "#{short_label} [#{backend_name}]", else: short_label

              benchmark(label, full_short_label, iterations, fn ->
                run_query(query_text, engine, conn, now)
              end)
            end

          print_summary_table(results)
        after
          Scry.Engine.Exqlite.Conn.close(sqlite_conn)
        end
      end)

    IO.puts("Total benchmark wall-clock time (generation included): #{format_duration(run_us)}")
    File.rm(db_path)
  end

  defp run_query(query_text, engine, conn, now) do
    {:ok, query} = Scry.TimeSeries.parse(query_text)
    {:ok, cursor} = Scry.TimeSeries.Executor.run(query, engine, conn, %{}, now)
    Scry.Core.Cursor.to_list(cursor)
  end

  # ---- Benchmark runner ----------------------------------------------------

  defp benchmark(label, short_label, iterations, fun) do
    # Untimed -- primes the OS-level file-page cache so the first
    # *timed* iteration isn't penalized for a cold-cache disk read none
    # of the others will pay either.
    fun.()

    timings = for _ <- 1..iterations, do: :timer.tc(fun)
    durations_us = Enum.map(timings, &elem(&1, 0))
    rows = timings |> List.first() |> elem(1)

    result = %{
      label: label,
      short_label: short_label,
      iterations: iterations,
      rows_returned: length(rows),
      stats: duration_stats(durations_us),
      mem: measure_memory(fun)
    }

    print_result(result)
    result
  end

  defp duration_stats(durations_us) do
    n = length(durations_us)
    total = Enum.sum(durations_us)
    avg = total / n
    sorted = Enum.sort(durations_us)

    median =
      if rem(n, 2) == 1 do
        Enum.at(sorted, div(n, 2)) * 1.0
      else
        (Enum.at(sorted, div(n, 2) - 1) + Enum.at(sorted, div(n, 2))) / 2
      end

    variance =
      Enum.reduce(durations_us, 0.0, fn x, acc -> acc + :math.pow(x - avg, 2) end) / n

    %{
      total_us: total,
      avg_us: avg,
      min_us: Enum.min(durations_us) * 1.0,
      max_us: Enum.max(durations_us) * 1.0,
      median_us: median,
      stddev_us: :math.sqrt(variance)
    }
  end

  # Bracketed by an explicit GC + settle before *and* after `fun.()`,
  # separately from the timing loop above -- interleaving `:erlang.
  # garbage_collect/0` and `Process.sleep/1` into the timed iterations
  # would inflate every duration by a fixed, irrelevant amount.
  defp measure_memory(fun) do
    :erlang.garbage_collect()
    Process.sleep(50)
    before_mem = :erlang.memory(:total)

    fun.()

    immediate = :erlang.memory(:total)
    :erlang.garbage_collect()
    Process.sleep(50)
    settled = :erlang.memory(:total)

    %{immediate_bytes: immediate - before_mem, settled_bytes: settled - before_mem}
  end

  defp print_result(%{
         label: label,
         iterations: iterations,
         rows_returned: rows_returned,
         stats: s,
         mem: m
       }) do
    IO.puts("""

    #{label}
      rows returned: #{format_int(rows_returned)} (#{iterations} timed iterations, +1 untimed warmup)
      duration:      avg #{format_duration(s.avg_us)} (min #{format_duration(s.min_us)}, median #{format_duration(s.median_us)}, max #{format_duration(s.max_us)}, stddev #{format_duration(s.stddev_us)})
                     total #{format_duration(s.total_us)} across all #{iterations} timed iterations
      memory:        immediate #{format_mb(m.immediate_bytes)}, settled after GC #{format_mb(m.settled_bytes)}\
    """)
  end

  defp print_summary_table(results) do
    columns = [
      {"query [backend]", 30, :left},
      {"rows returned", 13, :right},
      {"avg duration", 12, :right},
      {"settled mem", 12, :right}
    ]

    IO.puts("\nSummary")
    IO.puts(render_row(columns))
    IO.puts(String.duplicate("-", Enum.sum(Enum.map(columns, fn {_, w, _} -> w + 3 end))))

    Enum.each(results, fn r ->
      cells = [
        {r.short_label, 30, :left},
        {format_int(r.rows_returned), 13, :right},
        {format_duration(r.stats.avg_us), 12, :right},
        {format_mb(r.mem.settled_bytes), 12, :right}
      ]

      IO.puts(render_row(cells))
    end)
  end

  defp render_row(cells) do
    cells
    |> Enum.map(fn
      {text, width, :left} ->
        text |> to_string() |> String.slice(0, width) |> String.pad_trailing(width)

      {text, width, :right} ->
        String.pad_leading(to_string(text), width)
    end)
    |> Enum.join(" | ")
  end

  defp format_duration(us) when us >= 1_000_000, do: "#{Float.round(us / 1_000_000, 3)} s"
  defp format_duration(us) when us >= 1_000, do: "#{Float.round(us / 1_000, 2)} ms"
  defp format_duration(us), do: "#{Float.round(us * 1.0, 1)} µs"

  defp format_mb(bytes) do
    mb = bytes / 1_048_576
    sign = if mb >= 0, do: "+", else: ""
    "#{sign}#{Float.round(mb, 2)} MB"
  end

  defp format_int(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  # ---- Generation ------------------------------------------------------

  # Builds the SQLite database (always) and, when `compare_ets?` is
  # true, a comparably-sized `Scry.Engine.ETS.Conn` from the exact same
  # generated rows, in one pass -- batched (`@batch_size` rows at a
  # time via `Stream.chunk_every/2`, never the whole `row_count`
  # materialized as a single Elixir list) so peak memory during
  # generation itself doesn't scale with `--rows`.
  defp generate(db_path, row_count, base_time, compare_ets?) do
    {:ok, sqlite_conn} = Scry.Engine.Exqlite.Conn.open(db_path)
    db = sqlite_conn.db

    :ok =
      Exqlite.Sqlite3.execute(db, """
      CREATE TABLE metrics (id INTEGER PRIMARY KEY, host TEXT, timestamp TEXT, value REAL)
      """)

    :ok = Exqlite.Sqlite3.execute(db, "BEGIN")
    {:ok, stmt} = Exqlite.Sqlite3.prepare(db, "INSERT INTO metrics VALUES (?, ?, ?, ?)")
    host_count = length(@hosts)

    ets_conn = if compare_ets?, do: Scry.Engine.ETS.Conn.new(%{}, keys: [])

    ets_conn =
      1..row_count
      |> Stream.chunk_every(@batch_size)
      |> Enum.reduce(ets_conn, fn chunk, ets_conn ->
        rows =
          Enum.map(chunk, fn i ->
            %{
              "id" => i,
              "host" => Enum.at(@hosts, rem(i, host_count)),
              "timestamp" => DateTime.add(base_time, i * 60, :second),
              "value" => 10.0 + rem(i, 90) / 1.0
            }
          end)

        Enum.each(rows, fn row ->
          :ok =
            Exqlite.Sqlite3.bind(stmt, [
              row["id"],
              row["host"],
              DateTime.to_iso8601(row["timestamp"]),
              row["value"]
            ])

          :done = Exqlite.Sqlite3.step(db, stmt)
        end)

        put_batch(ets_conn, ["metrics"], rows)
      end)

    :ok = Exqlite.Sqlite3.execute(db, "COMMIT")
    Exqlite.Sqlite3.release(db, stmt)

    {sqlite_conn, ets_conn}
  end

  defp put_batch(nil, _source, _rows), do: nil
  defp put_batch(ets_conn, source, rows), do: Scry.Engine.ETS.Conn.put(ets_conn, source, rows)
end
