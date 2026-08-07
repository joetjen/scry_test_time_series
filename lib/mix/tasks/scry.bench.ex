defmodule Mix.Tasks.Scry.Bench do
  @shortdoc "Measures ScryTimeSeries.Executor's memory behavior against a real, embedded SQLite database"

  @moduledoc """
  Generates a real SQLite database (`metrics`, via `exqlite`'s own
  low-level `Exqlite.Sqlite3` NIF API -- not `DBConnection.stream/4`,
  whose own cursor is scoped to the transaction that created it and
  therefore unusable across a `fetch/2` call boundary) and reports the
  actual process-memory delta `ScryTimeSeries.Executor.run/5` incurs
  for a handful of representative queries -- `LAST <duration> OF
  <field>` actually filtering rows, a flat aggregate over the whole
  table, and a low-cardinality `GROUP BY host`. This is the sibling of
  `scry_test_engine_core`'s own `mix scry.bench` (its own moduledoc has
  the full "why a real embedded database, not a scratch script"
  reasoning), adapted to this package's own time-series shape.

      $ mix scry.bench
      $ mix scry.bench --rows 1000000

  `--rows` (default 100,000) controls the generated scale, spread
  across a fixed set of hosts, one row per (simulated) minute. The
  database is generated fresh into a tmp file on every run (deleted
  again once the run completes) -- regeneration at the default scale
  takes a few seconds; a much larger `--rows` trades that for a more
  realistic (and slower) run.

  Each measurement reports two numbers: the *immediate* delta (right
  after the operation returns -- includes not-yet-reclaimed garbage
  the operation churned through) and the *settled* delta (after an
  explicit `:erlang.garbage_collect/0` -- what's actually still
  retained). `:erlang.memory(:total)` reports allocator-held memory,
  not strictly live data, so even a genuinely O(1)-memory streaming
  pass over a huge table can show a large *immediate* number purely
  from allocator churn; the settled number is the one that actually
  answers "did this retain the whole source in memory."
  """

  use Mix.Task

  @default_rows 100_000
  @hosts ~w(host-1 host-2 host-3 host-4 host-5)

  defmodule Engine do
    @moduledoc false
    @behaviour ScryCore.EngineBehaviour

    # `timestamp` is stored as `TEXT` (SQLite has no native timestamp
    # type) -- parsed back into a real `DateTime.t()` here, before
    # `fetch/2` ever hands the row back, the same way any real backend's
    # own driver would for a genuinely timestamp-typed column.
    # `ScryTimeSeries.Executor`'s own moduledoc documents why this
    # matters: `LAST`'s own generated threshold is a real `DateTime`,
    # and comparing it against a raw string silently filters *nothing*.
    @impl true
    def fetch(db_path, ["metrics"]) do
      {:ok, conn} = Exqlite.Sqlite3.open(db_path, mode: :readonly)
      {:ok, stmt} = Exqlite.Sqlite3.prepare(conn, "SELECT host, timestamp, value FROM metrics")

      stream =
        Stream.resource(
          fn -> {conn, stmt} end,
          fn {conn, stmt} = state ->
            case Exqlite.Sqlite3.step(conn, stmt) do
              {:row, [host, timestamp, value]} -> {[row(host, timestamp, value)], state}
              :done -> {:halt, state}
            end
          end,
          fn {conn, stmt} ->
            Exqlite.Sqlite3.release(conn, stmt)
            Exqlite.Sqlite3.close(conn)
          end
        )

      {:ok, stream}
    end

    def fetch(_conn, source), do: {:error, {:no_such_source, source}}

    defp row(host, timestamp, value) do
      {:ok, dt, _offset} = DateTime.from_iso8601(timestamp)
      %{"host" => host, "timestamp" => dt, "value" => value}
    end
  end

  @impl Mix.Task
  def run(argv) do
    Mix.Task.run("app.start")

    {switches, _args} = OptionParser.parse!(argv, strict: [rows: :integer])
    row_count = switches[:rows] || @default_rows

    db_path = Path.join(System.tmp_dir!(), "scry_test_engine_time_series_bench.db")
    File.rm(db_path)

    try do
      base_time = ~U[2026-01-01 00:00:00Z]
      # Row `i` (1..row_count) gets timestamp `base_time + i*60s` --
      # `now` matches the *last* generated row's own timestamp exactly,
      # so `LAST 5m OF timestamp` has a real, small, non-empty trailing
      # window to filter down to.
      now = DateTime.add(base_time, row_count * 60, :second)

      generate(db_path, row_count, base_time)

      IO.puts(
        "\n#{row_count} rows across #{length(@hosts)} hosts -- memory delta through " <>
          "ScryTimeSeries.Executor.run/5\n"
      )

      measure("LAST 5m OF timestamp (a real, non-adversarial trailing-window filter)", fn ->
        run_to_list("SELECT metrics LAST 5m OF timestamp { host, value }", db_path, now)
      end)

      measure("no LIMIT, flat avg(value) over the whole table (O(1) groups)", fn ->
        run_to_list("SELECT metrics { a: avg(value) }", db_path, now)
      end)

      measure("GROUP BY host (#{length(@hosts)} distinct groups) -- count + avg(value)", fn ->
        run_to_list(
          "SELECT metrics GROUP BY host { host, n: count(value), a: avg(value) }",
          db_path,
          now
        )
      end)
    after
      File.rm(db_path)
    end
  end

  defp run_to_list(query_text, db_path, now) do
    {:ok, query} = ScryTimeSeries.parse(query_text)
    {:ok, cursor} = ScryTimeSeries.Executor.run(query, Engine, db_path, %{}, now)
    ScryCore.Cursor.to_list(cursor)
  end

  defp measure(label, fun) do
    :erlang.garbage_collect()
    Process.sleep(50)
    before_mem = :erlang.memory(:total)

    fun.()

    immediate = :erlang.memory(:total)
    :erlang.garbage_collect()
    Process.sleep(50)
    settled = :erlang.memory(:total)

    immediate_mb = Float.round((immediate - before_mem) / 1_048_576, 1)
    settled_mb = Float.round((settled - before_mem) / 1_048_576, 1)

    IO.puts(
      "  #{String.pad_trailing(label, 78)}\n" <>
        "    immediate: +#{immediate_mb} MB, settled after GC: +#{settled_mb} MB"
    )
  end

  defp generate(db_path, row_count, base_time) do
    {:ok, conn} = Exqlite.Sqlite3.open(db_path)

    :ok =
      Exqlite.Sqlite3.execute(conn, """
      CREATE TABLE metrics (
        id INTEGER PRIMARY KEY, host TEXT, timestamp TEXT, value REAL
      )
      """)

    IO.write("Generating #{row_count} metric rows...")

    :ok = Exqlite.Sqlite3.execute(conn, "BEGIN")
    {:ok, stmt} = Exqlite.Sqlite3.prepare(conn, "INSERT INTO metrics VALUES (?, ?, ?, ?)")
    host_count = length(@hosts)

    Enum.each(1..row_count, fn i ->
      host = Enum.at(@hosts, rem(i, host_count))
      timestamp = base_time |> DateTime.add(i * 60, :second) |> DateTime.to_iso8601()
      value = 10.0 + rem(i, 90) / 1.0

      :ok = Exqlite.Sqlite3.bind(stmt, [i, host, timestamp, value])
      :done = Exqlite.Sqlite3.step(conn, stmt)
    end)

    :ok = Exqlite.Sqlite3.execute(conn, "COMMIT")
    Exqlite.Sqlite3.release(conn, stmt)
    Exqlite.Sqlite3.close(conn)
    IO.puts(" done.")
  end
end
