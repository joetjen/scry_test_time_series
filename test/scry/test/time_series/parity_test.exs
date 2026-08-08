defmodule Scry.Test.TimeSeries.ParityTest do
  @moduledoc """
  The genuine, automated proof the whole pushdown design rests on: the
  same query, run against all three `Scry.Test.TimeSeries.Conn`
  backends (`in_memory/0` -- no pushdown at all, always correct by
  construction; `ets/0` -- no keys declared for this dataset, so also
  a full scan in practice; `sqlite/0` -- real SQL pushdown, including a
  `DateTime` `WHERE` literal, bound as its own Unix epoch integer by
  `Scry.Engine.Exqlite.WhereTranslator`), produces *exactly* the same
  rows for a plain filter and for `LAST <duration> OF <field>` actually
  filtering rows -- the same representative spread `seed_test.exs`
  already covers for the in-memory backend alone, now cross-checked
  against the other two.

  `GROUP BY` + `avg(...)` is **not** part of that same byte-identical
  guarantee any more, deliberately: `scry_core`'s own `CHANGELOG.md`
  has the full reasoning for relaxing "exact rational arithmetic
  regardless of backend" to a per-engine capability, and `Scry.Engine.
  Exqlite`'s own `avg` pushdown returns a native, inexact SQL float
  specifically. That test is split into a structural-parity assertion
  (grouping membership and row count agree across all three) plus a
  separate per-backend numeric assertion -- exact `Scry.Core.Rational`
  for `in_memory`/`ets` (neither ever leaves Elixir-native arithmetic),
  float-with-tolerance for `sqlite`.
  """

  use ExUnit.Case, async: true

  alias Scry.Core.{Cursor, Row}
  alias Scry.Test.TimeSeries.Conn

  @now ~U[2026-01-01 00:12:00Z]

  defp materialize({:ok, cursor}), do: {:ok, cursor |> Cursor.to_list() |> Enum.map(&to_plain/1)}

  defp to_plain(%Row{} = row), do: Row.to_map(row)
  defp to_plain(row), do: row

  defp run(engine, conn, query_text) do
    {:ok, query} = Scry.TimeSeries.parse(query_text)
    Scry.TimeSeries.Executor.run(query, engine, conn, %{}, @now) |> materialize()
  end

  # `sort_key` puts every backend's own rows into the same deterministic
  # order before comparing -- necessary, not cosmetic: none of these
  # queries has a real `ORDER BY`, and neither `:ets.tab2list/1` nor
  # SQLite's own row order is guaranteed to match a plain list's.
  defp assert_parity(query_text, sort_key) do
    results =
      for {engine, conn} <- [Conn.in_memory(), Conn.ets(), Conn.sqlite()] do
        assert {:ok, rows} = run(engine, conn, query_text)
        Enum.sort_by(rows, sort_key)
      end

    [first | rest] = results
    Enum.each(rest, &assert(&1 == first))
    first
  end

  test "a plain WHERE filter over cpu_usage" do
    query = ~s(SELECT cpu_usage WHERE host = "web-1" { value })

    assert assert_parity(query, & &1["value"]) == [
             %{"value" => 45.2},
             %{"value" => 48.7},
             %{"value" => 52.1}
           ]
  end

  test "GROUP BY host + avg(duration_ms) over http_requests -- structural parity, then per-backend numeric assertions" do
    query_text = "SELECT http_requests GROUP BY host { host, avg_ms: avg(duration_ms) }"

    by_engine =
      for {engine, conn} <- [Conn.in_memory(), Conn.ets(), Conn.sqlite()], into: %{} do
        assert {:ok, rows} = run(engine, conn, query_text)
        {engine, Map.new(rows, fn %{"host" => host, "avg_ms" => avg} -> {host, avg} end)}
      end

    # Structural parity: every backend agrees on which hosts group
    # together -- the part of this query with no legitimate reason to
    # ever diverge.
    grouping_keys =
      Enum.map(by_engine, fn {_engine, by_host} -> by_host |> Map.keys() |> Enum.sort() end)

    [first_keys | rest_keys] = grouping_keys
    Enum.each(rest_keys, &assert(&1 == first_keys))

    # Per-backend numeric assertion: in_memory/ets never leave
    # Elixir-native arithmetic, so they stay exact Rational; sqlite's
    # own native AVG() is a deliberately inexact float (scry_core's
    # own CHANGELOG.md has the full exactness-relaxation reasoning).
    for engine <- [Scry.Engine.InMemory, Scry.Engine.ETS] do
      by_host = by_engine[engine]
      assert by_host["db-1"] == Scry.Core.Rational.new(28, 3)
      assert by_host["web-1"] == Scry.Core.Rational.new(1297, 3)
      assert by_host["web-2"] == Scry.Core.Rational.new(91, 3)
    end

    sqlite_by_host = by_engine[Scry.Engine.Exqlite]
    assert Enum.all?(Map.values(sqlite_by_host), &is_float/1)
    assert_in_delta sqlite_by_host["db-1"], 28 / 3, 0.001
    assert_in_delta sqlite_by_host["web-1"], 1297 / 3, 0.001
    assert_in_delta sqlite_by_host["web-2"], 91 / 3, 0.001
  end

  test "LAST <duration> OF <field> actually filters rows, identically across all three backends" do
    query = "SELECT cpu_usage LAST 5m OF timestamp { host, value }"

    assert assert_parity(query, & &1["host"]) == [
             %{"host" => "db-1", "value" => 75.9},
             %{"host" => "web-1", "value" => 48.7},
             %{"host" => "web-2", "value" => 55.6}
           ]
  end
end
