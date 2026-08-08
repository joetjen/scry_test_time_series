defmodule Mix.Tasks.Scry.Bench do
  @shortdoc "Benchmarks Scry.TimeSeries.Executor's speed and memory against real engines at scale"

  @moduledoc """
  Generates a real SQLite database (`metrics`) and runs `LAST <duration>
  OF <field>` actually filtering rows, a flat aggregate over the whole
  table, and a low-cardinality `GROUP BY host` three ways side by side:

    * **`raw sql`** -- the equivalent query issued directly against the
      open SQLite connection via `Exqlite.Sqlite3`, bypassing Scry
      entirely. The baseline: however fast SQLite itself can answer
      this, with none of Scry's own parsing/execution overhead.
    * **`sqlite`** -- the same query, as Scry query text, through
      `Scry.TimeSeries.Executor.run/5` and plain `Scry.Engine.Exqlite`
      (real `execute/3` SQL compilation, batched `multi_step/3`
      fetching, a connection opened once and reused across every
      query) -- answers "how much does going through Scry actually
      cost, on top of the same database".
    * **`ets`** (only with `--compare-ets`) -- the same query again,
      against a comparably-sized `Scry.Engine.ETS` dataset instead.

  This is the sibling of `scry_test_core`'s own `mix scry.bench` (its
  own moduledoc has the full "why a real embedded database, not a
  scratch script" reasoning), adapted to this package's own time-series
  shape.

      $ mix scry.bench
      $ mix scry.bench --rows 1000000
      $ mix scry.bench --rows 1000000 --iterations 10
      $ mix scry.bench --compare-ets
      $ mix scry.bench --yes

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
  `DateTime.t()` natively, whereas SQLite's own copy stores it as its
  own Unix epoch (microseconds) integer, matching `Scry.Engine.Exqlite.
  WhereTranslator`'s own `DateTime` literal encoding) and runs every
  query against it too. Off by default, same reasoning as `scry_test_core`'s
  own identical flag: it roughly doubles both generation time and peak
  memory, and this dataset has no field unique per row (`Scry.Test.
  TimeSeries.Seed.keys/0`'s own moduledoc has the reasoning), so `Scry.
  Engine.ETS`'s own `execute/3` never actually gets to push anything
  down here either way -- this comparison is about ETS-native term
  storage vs. SQLite for the same queries, not about a key-lookup win.

  `Scry.Test.TimeSeries.Conn.in_memory/1` is deliberately never part of
  this comparison at benchmark scale, same reasoning as `scry_test_core`'s
  own bench task: loading `--rows` rows into a plain Elixir list is
  exactly the "read everything into memory and scan it by hand" behavior
  this whole engine-pushdown architecture exists to get away from.

  ## Before it runs

  At the default scale this can take several minutes (mostly database
  generation) and uses real CPU/memory/disk while it runs, so this task
  asks for confirmation before doing any of that work -- `--yes` (or
  `-y`) skips the prompt, for scripted/non-interactive use. Once
  confirmed, generation prints its own running progress (rows written
  so far, updated in place) rather than going silent until done, and
  every benchmarked query prints a line as each of its warmup/timed
  runs starts and finishes -- the concrete fix for this task's own
  original failure mode, a run that looked hung with no way to tell it
  apart from one that was just slow.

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

  A boxed summary table across every query/backend runs at the end,
  followed by a "Scry overhead" table converting the raw `raw sql` vs.
  `sqlite` durations into a plain "N.NNx" reading per query -- and,
  with `--compare-ets`, a second comparison table for `sqlite` vs.
  `ets` -- then the benchmark's own total wall-clock time (database/
  table generation included).
  """

  use Mix.Task

  @default_rows 10_000_000
  @default_iterations 3
  @batch_size 10_000
  @progress_interval 250_000
  @hosts ~w(host-1 host-2 host-3 host-4 host-5)

  @impl Mix.Task
  def run(argv) do
    Mix.Task.run("app.start")

    {switches, _args} =
      OptionParser.parse!(argv,
        strict: [rows: :integer, iterations: :integer, compare_ets: :boolean, yes: :boolean],
        aliases: [y: :yes]
      )

    row_count = switches[:rows] || @default_rows
    iterations = switches[:iterations] || @default_iterations
    compare_ets? = switches[:compare_ets] || false

    if switches[:yes] || confirm?(row_count, compare_ets?) do
      run_benchmark(row_count, iterations, compare_ets?)
    else
      IO.puts("Aborted -- nothing was generated or run.")
    end
  end

  defp confirm?(row_count, compare_ets?) do
    scale_note = if compare_ets?, do: " (roughly doubled again by --compare-ets)", else: ""

    IO.puts("""

    This will generate #{format_int(row_count)} metric rows across #{length(@hosts)} hosts#{scale_note} \
    in a temporary SQLite database and run several queries against them. At the default scale \
    this can take several minutes and uses real CPU/memory/disk while it runs.
    """)

    case IO.gets("Continue? [y/N] ") do
      answer when is_binary(answer) ->
        String.downcase(String.trim(answer)) in ["y", "yes"]

      _eof_or_error ->
        false
    end
  end

  defp run_benchmark(row_count, iterations, compare_ets?) do
    db_path = Path.join(System.tmp_dir!(), "scry_test_time_series_bench.db")
    File.rm(db_path)

    {run_us, _} =
      :timer.tc(fn ->
        base_time = ~U[2026-01-01 00:00:00Z]
        # `now` matches the *last* generated row's own timestamp exactly,
        # so `LAST 5m OF timestamp` has a real, small, non-empty
        # trailing window to filter down to.
        now = DateTime.add(base_time, row_count * 60, :second)

        {gen_us, {sqlite_conn, ets_conn}} =
          :timer.tc(fn -> generate(db_path, row_count, base_time, compare_ets?) end)

        IO.puts("\nDatabase ready in #{format_duration(gen_us)}.")

        try do
          IO.puts(
            "\n#{format_int(row_count)} rows across #{length(@hosts)} hosts -- " <>
              "#{iterations} timed iterations (+1 untimed warmup) per query/backend, through " <>
              "Scry.TimeSeries.Executor.run/5 (or raw SQL, for the \"raw sql\" backend)"
          )

          last_threshold =
            now |> DateTime.add(-300, :second) |> DateTime.to_unix(:microsecond)

          queries = [
            {"LAST 5m", "LAST 5m OF timestamp (a real, non-adversarial trailing-window filter)",
             "SELECT metrics LAST 5m OF timestamp { host, value }",
             "SELECT host, value FROM metrics WHERE timestamp >= #{last_threshold}"},
            {"avg(value), no GROUP BY",
             "no LIMIT, flat avg(value) over the whole table (O(1) groups)",
             "SELECT metrics { a: avg(value) }", "SELECT AVG(value) FROM metrics"},
            {"GROUP BY host",
             "GROUP BY host (#{length(@hosts)} distinct groups) -- count + avg(value)",
             "SELECT metrics GROUP BY host { host, n: count(value), a: avg(value) }",
             "SELECT host, COUNT(value), AVG(value) FROM metrics GROUP BY host"}
          ]

          backends =
            [
              {"raw sql", :raw, sqlite_conn.db},
              {"sqlite", :scry, {Scry.Engine.Exqlite, sqlite_conn}}
            ] ++
              if(compare_ets?, do: [{"ets", :scry, {Scry.Engine.ETS, ets_conn}}], else: [])

          results =
            for {short_label, label, query_text, raw_sql} <- queries,
                {backend_name, kind, target} <- backends do
              fun = query_fun(kind, target, query_text, raw_sql, now)
              benchmark(label, short_label, backend_name, iterations, fun)
            end

          print_summary_table(results)
          print_comparison_table(results, "raw sql", "sqlite", "Scry overhead (raw SQL vs. Scry)")

          if compare_ets? do
            print_comparison_table(results, "sqlite", "ets", "ETS vs. SQLite (both via Scry)")
          end
        after
          Scry.Engine.Exqlite.Conn.close(sqlite_conn)
        end
      end)

    IO.puts("\nDone in #{format_duration(run_us)} (generation included).")
    File.rm(db_path)
  end

  defp query_fun(:scry, {engine, conn}, query_text, _raw_sql, now) do
    fn -> run_query(query_text, engine, conn, now) end
  end

  defp query_fun(:raw, db, _query_text, raw_sql, _now) do
    fn -> run_query_raw(db, raw_sql) end
  end

  defp run_query(query_text, engine, conn, now) do
    {:ok, query} = Scry.TimeSeries.parse(query_text)
    {:ok, cursor} = Scry.TimeSeries.Executor.run(query, engine, conn, %{}, now)
    Scry.Core.Cursor.to_list(cursor)
  end

  # Bypasses Scry entirely -- the raw-SQL baseline `sqlite`'s own
  # duration gets compared against, to answer "how much does Scry
  # itself cost on top of the same database". Uses `multi_step/3`
  # (batched), the same primitive `Scry.Engine.Exqlite` itself is
  # built on, so the comparison isolates Scry's own overhead rather
  # than also comparing two different fetching strategies.
  defp run_query_raw(db, sql) do
    {:ok, stmt} = Exqlite.Sqlite3.prepare(db, sql)

    try do
      fetch_all_raw(db, stmt)
    after
      Exqlite.Sqlite3.release(db, stmt)
    end
  end

  defp fetch_all_raw(db, stmt) do
    case Exqlite.Sqlite3.multi_step(db, stmt, 2_000) do
      {:rows, rows} -> rows ++ fetch_all_raw(db, stmt)
      {:done, rows} -> rows
    end
  end

  # ---- Benchmark runner ----------------------------------------------------

  defp benchmark(label, short_label, backend_name, iterations, fun) do
    IO.puts("\nRunning: #{label} [#{backend_name}]")

    IO.write("  warmup...")
    {warmup_us, _} = :timer.tc(fun)
    IO.puts(" #{format_duration(warmup_us)}")

    timings =
      for i <- 1..iterations do
        IO.write("  iteration #{i}/#{iterations}...")
        {us, rows} = :timer.tc(fun)
        IO.puts(" #{format_duration(us)}")
        {us, rows}
      end

    durations_us = Enum.map(timings, &elem(&1, 0))
    rows = timings |> List.first() |> elem(1)

    IO.write("  measuring memory...")
    mem = measure_memory(fun)
    IO.puts(" done")

    result = %{
      query: short_label,
      backend: backend_name,
      label: label,
      iterations: iterations,
      rows_returned: length(rows),
      stats: duration_stats(durations_us),
      mem: mem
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
         iterations: iterations,
         rows_returned: rows_returned,
         stats: s,
         mem: m
       }) do
    IO.puts("""
      rows returned: #{format_int(rows_returned)} (#{iterations} timed iterations, +1 untimed warmup)
      duration:      avg #{format_duration(s.avg_us)} (min #{format_duration(s.min_us)}, median #{format_duration(s.median_us)}, max #{format_duration(s.max_us)}, stddev #{format_duration(s.stddev_us)})
                     total #{format_duration(s.total_us)} across all #{iterations} timed iterations
      memory:        immediate #{format_mb(m.immediate_bytes)}, settled after GC #{format_mb(m.settled_bytes)}\
    """)
  end

  # ---- Summary tables (box-drawn) -------------------------------------

  defp print_summary_table(results) do
    columns = [
      {"query", 25, :left},
      {"backend", 8, :left},
      {"rows returned", 13, :right},
      {"avg duration", 12, :right},
      {"settled mem", 12, :right}
    ]

    rows =
      Enum.map(results, fn r ->
        [
          {r.query, 25, :left},
          {r.backend, 8, :left},
          {format_int(r.rows_returned), 13, :right},
          {format_duration(r.stats.avg_us), 12, :right},
          {format_mb(r.mem.settled_bytes), 12, :right}
        ]
      end)

    IO.puts("\nSummary")
    print_box(columns, rows)
  end

  defp print_comparison_table(results, baseline, candidate, title) do
    columns = [
      {"query", 22, :left},
      {baseline, 12, :right},
      {candidate, 12, :right},
      {"result", 20, :right}
    ]

    rows =
      results
      |> Enum.group_by(& &1.query)
      |> Enum.map(fn {query, entries} -> comparison_row(query, entries, baseline, candidate) end)
      |> Enum.reject(&is_nil/1)

    if rows != [] do
      IO.puts("\n#{title}")
      print_box(columns, rows)
    end
  end

  defp comparison_row(query, entries, baseline, candidate) do
    with %{stats: %{avg_us: baseline_us}} <- Enum.find(entries, &(&1.backend == baseline)),
         %{stats: %{avg_us: candidate_us}} <- Enum.find(entries, &(&1.backend == candidate)) do
      {faster, ratio} =
        if baseline_us >= candidate_us,
          do: {candidate, safe_ratio(baseline_us, candidate_us)},
          else: {baseline, safe_ratio(candidate_us, baseline_us)}

      [
        {query, 22, :left},
        {format_duration(baseline_us), 12, :right},
        {format_duration(candidate_us), 12, :right},
        {"#{Float.round(ratio, 2)}x (#{faster})", 20, :right}
      ]
    else
      _ -> nil
    end
  end

  defp safe_ratio(_numerator, 0), do: 0.0
  defp safe_ratio(numerator, denominator), do: numerator / denominator

  defp print_box(columns, rows) do
    IO.puts(box_border(columns, "┌", "┬", "┐"))
    IO.puts(box_row(Enum.map(columns, fn {name, w, align} -> {name, w, align} end)))
    IO.puts(box_border(columns, "├", "┼", "┤"))
    Enum.each(rows, &IO.puts(box_row(&1)))
    IO.puts(box_border(columns, "└", "┴", "┘"))
  end

  defp box_border(columns, left, mid, right) do
    columns
    |> Enum.map(fn {_, w, _} -> String.duplicate("─", w + 2) end)
    |> Enum.join(mid)
    |> then(&(left <> &1 <> right))
  end

  defp box_row(cells) do
    cells
    |> Enum.map(fn
      {text, w, :left} ->
        " " <> (text |> to_string() |> String.slice(0, w) |> String.pad_trailing(w)) <> " "

      {text, w, :right} ->
        " " <> (text |> to_string() |> String.slice(0, w) |> String.pad_leading(w)) <> " "
    end)
    |> Enum.join("│")
    |> then(&("│" <> &1 <> "│"))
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
  # generation itself doesn't scale with `--rows`. Prints progress as
  # it goes (`report_progress/2`) rather than going silent until done
  # -- this task's own original failure mode.
  defp generate(db_path, row_count, base_time, compare_ets?) do
    {:ok, sqlite_conn} = Scry.Engine.Exqlite.Conn.open(db_path)
    db = sqlite_conn.db

    # `timestamp` is `INTEGER` (Unix epoch, microseconds), not `TEXT` --
    # matching `Scry.Engine.Exqlite.WhereTranslator`'s own `DateTime`
    # literal encoding exactly, so `LAST`'s own lowered predicate
    # genuinely pushes down instead of declining outright (its own
    # moduledoc has the full reasoning). Every column is genuinely
    # always populated below, so `NOT NULL` states that real guarantee
    # -- required for `Scry.Engine.Exqlite`'s own `execute/3` to push a
    # `WHERE`/aggregate down at all.
    :ok =
      Exqlite.Sqlite3.execute(db, """
      CREATE TABLE metrics (
        id INTEGER PRIMARY KEY,
        host TEXT NOT NULL,
        timestamp INTEGER NOT NULL,
        value REAL NOT NULL
      )
      """)

    ets_conn = if compare_ets?, do: Scry.Engine.ETS.Conn.new(%{}, keys: [])

    IO.puts("Generating #{format_int(row_count)} metric rows...")

    :ok = Exqlite.Sqlite3.execute(db, "BEGIN")
    {:ok, stmt} = Exqlite.Sqlite3.prepare(db, "INSERT INTO metrics VALUES (?, ?, ?, ?)")
    host_count = length(@hosts)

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
              DateTime.to_unix(row["timestamp"], :microsecond),
              row["value"]
            ])

          :done = Exqlite.Sqlite3.step(db, stmt)
        end)

        report_progress(List.last(chunk), row_count)
        put_batch(ets_conn, ["metrics"], rows)
      end)

    IO.write("\n")
    :ok = Exqlite.Sqlite3.execute(db, "COMMIT")
    Exqlite.Sqlite3.release(db, stmt)

    {sqlite_conn, ets_conn}
  end

  # `\r` (carriage return, no newline) repaints the same terminal line
  # instead of scrolling once per batch -- an ordinary progress-bar
  # technique. Always reports the final `done == total` batch
  # regardless of `@progress_interval`, so a table smaller than one
  # interval still shows 100% rather than nothing at all.
  defp report_progress(done, total) do
    if rem(done, @progress_interval) < @batch_size or done == total do
      percent = Float.round(done / total * 100, 1)
      IO.write("\r  #{format_int(done)} / #{format_int(total)} (#{percent}%)")
    end
  end

  defp put_batch(nil, _source, _rows), do: nil
  defp put_batch(ets_conn, source, rows), do: Scry.Engine.ETS.Conn.put(ets_conn, source, rows)
end
