defmodule Scry.Test.TimeSeries.Conn do
  @moduledoc """
  Three constructors, one shared dataset -- each returns a ready
  `{engine_module, conn}` pair, straight into `Scry.TimeSeries.
  Executor.run/5`'s own second and third arguments, backed by a real
  `Scry.Core.EngineBehaviour` implementation instead of this package
  rolling its own (mirroring `scry_test_core`'s own identical shape,
  built for a real kind instead of core's degenerate one):

    * `in_memory/1` -- `Scry.Engine.InMemory`, no pushdown at all.
    * `ets/1` -- `Scry.Engine.ETS`, with no keys declared (`Scry.Test.
      TimeSeries.Seed.keys/0` is deliberately empty -- neither seed
      table has a single field unique per row, so `execute/3` always
      takes its full-scan fallback here; a real, honest finding, not
      an oversight, see that function's own moduledoc).
    * `sqlite/1` -- plain `Scry.Engine.Exqlite`, over a fresh in-memory
      (`":memory:"`) SQLite database. No decoding wrapper needed:
      `Scry.Engine.Exqlite.WhereTranslator` itself translates a real
      `DateTime.t()` `WHERE` literal (`LAST`'s own generated predicate,
      lowered by `Scry.TimeSeries.Executor` before any engine sees it)
      into its own Unix epoch (microseconds) integer bind value -- so
      `timestamp` is seeded as that same epoch-microseconds `INTEGER`
      here, not an ISO 8601 string, and no post-fetch decode step is
      needed either. A `"timestamp"` field in a returned row is
      therefore a raw integer for this backend specifically, not a
      `DateTime.t()` -- a real, honest, documented difference from the
      other two backends, not silently papered over (see `parity_test.
      exs`'s own handling of it).

  All three default to `Scry.Test.TimeSeries.Seed.data()` when called
  with no argument. Passing a custom `data()` map still works on every
  constructor, same shape `Conn.new/1` used to accept on this
  package's own now-removed engine.

  ## Usage

      {engine, conn} = Scry.Test.TimeSeries.Conn.in_memory()

      {:ok, query} = Scry.TimeSeries.parse(~s(SELECT cpu_usage LAST 5m OF timestamp { value }))

      {:ok, cursor} =
        Scry.TimeSeries.Executor.run(query, engine, conn, %{}, ~U[2026-01-01 00:12:00Z])

      rows = Scry.Core.Cursor.to_list(cursor)

  Swapping `in_memory()` for `ets()` or `sqlite()` above runs the exact
  same query against a different backend, no other code changed.

  `sqlite/1`'s own database lives entirely in memory (`":memory:"`, an
  ordinary SQLite feature -- no temp file, nothing to clean up, a fresh
  database on every call), declaring a real column type (`INTEGER`/
  `REAL`/`TEXT`, inferred from the seed data's own consistent per-column
  Elixir/`DateTime` value types) and `NOT NULL` on every column -- both
  genuinely true of this fixed dataset, and required for `Scry.Engine.
  Exqlite`'s own `execute/3` to push a `WHERE`/aggregate/ordering
  comparison down at all. This is test-fixture generation from this
  package's own trusted `Seed` data (or a caller's own trusted test
  data), not a real adapter accepting arbitrary query input, so
  table/column names are interpolated directly rather than validated
  the way `Scry.Engine.Exqlite`'s own `execute/3` treats a `source`
  (untrusted, query-supplied) value.
  """

  alias Scry.Engine.ETS
  alias Scry.Engine.Exqlite, as: SqliteEngine
  alias Scry.Engine.InMemory
  alias Scry.Test.TimeSeries.Seed

  @typedoc "Keyed by source path (e.g. `[\"metrics\"]`), matching `Scry.Core.Query.source`."
  @type data :: %{optional([String.t()]) => [Scry.Core.EngineBehaviour.row()]}

  @doc "`{Scry.Engine.InMemory, conn}`, prefilled with `data` (`Scry.Test.TimeSeries.Seed.data/0` by default)."
  @spec in_memory(data()) :: {module(), InMemory.Conn.t()}
  def in_memory(data \\ Seed.data()) when is_map(data) do
    {InMemory, InMemory.Conn.new(data)}
  end

  @doc """
  `{Scry.Engine.ETS, conn}`, the same dataset loaded into one ETS table
  per source -- with no keys declared, so `execute/3` always falls back
  to a full scan against this dataset (`Scry.Test.TimeSeries.Seed.
  keys/0`'s own moduledoc has the reasoning).
  """
  @spec ets(data()) :: {module(), ETS.Conn.t()}
  def ets(data \\ Seed.data()) when is_map(data) do
    {ETS, ETS.Conn.new(data, keys: Seed.keys())}
  end

  @doc """
  `{Scry.Engine.Exqlite, conn}`, the same dataset loaded into a fresh
  in-memory SQLite database -- a `%DateTime{}` value encoded as its own
  Unix epoch (microseconds) integer on the way in, matching exactly how
  `Scry.Engine.Exqlite.WhereTranslator` binds a `DateTime.t()` `WHERE`
  literal (its own moduledoc has the full reasoning), so `LAST`'s own
  lowered predicate genuinely pushes down with no decoding wrapper
  needed on either side.
  """
  @spec sqlite(data()) :: {module(), SqliteEngine.Conn.t()}
  def sqlite(data \\ Seed.data()) when is_map(data) do
    {:ok, conn} = SqliteEngine.Conn.open(":memory:")
    Enum.each(data, fn {[table], rows} -> load_table(conn, table, rows) end)
    {SqliteEngine, conn}
  end

  defp load_table(_conn, _table, []), do: :ok

  defp load_table(%SqliteEngine.Conn{db: db}, table, [first_row | _] = rows) do
    columns = first_row |> Map.keys() |> Enum.sort()
    column_list = Enum.join(columns, ", ")

    column_defs =
      columns
      |> Enum.map(&"#{&1} #{sql_type(Map.fetch!(first_row, &1))} NOT NULL")
      |> Enum.join(", ")

    :ok = Exqlite.Sqlite3.execute(db, "CREATE TABLE #{table} (#{column_defs})")

    placeholders = columns |> Enum.map(fn _ -> "?" end) |> Enum.join(", ")

    {:ok, stmt} =
      Exqlite.Sqlite3.prepare(
        db,
        "INSERT INTO #{table} (#{column_list}) VALUES (#{placeholders})"
      )

    Enum.each(rows, fn row ->
      values = Enum.map(columns, fn column -> row |> Map.get(column) |> encode_value() end)
      :ok = Exqlite.Sqlite3.bind(stmt, values)
      :done = Exqlite.Sqlite3.step(db, stmt)
    end)

    Exqlite.Sqlite3.release(db, stmt)
  end

  # Matches `Scry.Engine.Exqlite.WhereTranslator.bind_value/1`'s own
  # epoch-microseconds encoding exactly -- the column and the `WHERE`
  # literal comparing against it must agree on the same representation,
  # or `Scry.Engine.Exqlite.SqlCompiler`'s own type-affinity check would
  # (correctly) decline the comparison.
  defp sql_type(%DateTime{}), do: "INTEGER"
  defp sql_type(value) when is_integer(value), do: "INTEGER"
  defp sql_type(value) when is_float(value), do: "REAL"
  defp sql_type(value) when is_binary(value), do: "TEXT"

  defp encode_value(%DateTime{} = datetime), do: DateTime.to_unix(datetime, :microsecond)
  defp encode_value(value), do: value
end
