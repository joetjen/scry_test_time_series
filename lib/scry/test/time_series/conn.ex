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
      table has a single field unique per row, so `fetch/3` always
      takes its full-scan fallback here; a real, honest finding, not
      an oversight, see that function's own moduledoc).
    * `sqlite/1` -- `Scry.Test.TimeSeries.SqliteEngine`, a thin
      decoding wrapper around `Scry.Engine.Exqlite` over a fresh
      in-memory (`":memory:"`) SQLite database. Plain `Scry.Engine.
      Exqlite` alone can't serve this dataset correctly: SQLite has no
      native timestamp type, so a `"timestamp"` column round-trips as
      a raw string, and `LAST` needs a real `DateTime.t()` to compare
      against -- `SqliteEngine`'s own moduledoc has the full reasoning.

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
  database on every call), converting a `%DateTime{}` value to its own
  ISO 8601 string on the way in (a raw struct isn't something `exqlite`
  itself knows how to bind) and back on the way out (`SqliteEngine`).
  This is test-fixture generation from this package's own trusted
  `Seed` data (or a caller's own trusted test data), not a real adapter
  accepting arbitrary query input, so table/column names are
  interpolated directly rather than validated the way `Scry.Engine.
  Exqlite`'s own `fetch/2,3` treat a `source` (untrusted, query-
  supplied) value.
  """

  alias Scry.Engine.ETS
  alias Scry.Engine.Exqlite, as: SqliteDriver
  alias Scry.Engine.InMemory
  alias Scry.Test.TimeSeries.{Seed, SqliteEngine}

  @typedoc "Keyed by source path (e.g. `[\"metrics\"]`), matching `Scry.Core.Query.source`."
  @type data :: %{optional([String.t()]) => [Scry.Core.EngineBehaviour.row()]}

  @doc "`{Scry.Engine.InMemory, conn}`, prefilled with `data` (`Scry.Test.TimeSeries.Seed.data/0` by default)."
  @spec in_memory(data()) :: {module(), InMemory.Conn.t()}
  def in_memory(data \\ Seed.data()) when is_map(data) do
    {InMemory, InMemory.Conn.new(data)}
  end

  @doc """
  `{Scry.Engine.ETS, conn}`, the same dataset loaded into one ETS table
  per source -- with no keys declared, so `fetch/3` always falls back
  to a full scan against this dataset (`Scry.Test.TimeSeries.Seed.
  keys/0`'s own moduledoc has the reasoning).
  """
  @spec ets(data()) :: {module(), ETS.Conn.t()}
  def ets(data \\ Seed.data()) when is_map(data) do
    {ETS, ETS.Conn.new(data, keys: Seed.keys())}
  end

  @doc """
  `{Scry.Test.TimeSeries.SqliteEngine, conn}`, the same dataset loaded
  into a fresh in-memory SQLite database, `DateTime` fields converted
  to ISO 8601 text on the way in and decoded back on the way out.
  """
  @spec sqlite(data()) :: {module(), SqliteDriver.Conn.t()}
  def sqlite(data \\ Seed.data()) when is_map(data) do
    {:ok, conn} = SqliteDriver.Conn.open(":memory:")
    Enum.each(data, fn {[table], rows} -> load_table(conn, table, rows) end)
    {SqliteEngine, conn}
  end

  defp load_table(_conn, _table, []), do: :ok

  defp load_table(%SqliteDriver.Conn{db: db}, table, [first_row | _] = rows) do
    columns = first_row |> Map.keys() |> Enum.sort()
    column_list = Enum.join(columns, ", ")

    :ok = Exqlite.Sqlite3.execute(db, "CREATE TABLE #{table} (#{column_list})")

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

  defp encode_value(%DateTime{} = datetime), do: DateTime.to_iso8601(datetime)
  defp encode_value(value), do: value
end
