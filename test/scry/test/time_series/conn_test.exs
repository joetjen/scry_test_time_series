defmodule Scry.Test.TimeSeries.ConnTest do
  @moduledoc """
  `Scry.Test.TimeSeries.Conn` -- confirms each of the three
  constructors (`in_memory/1`, `ets/1`, `sqlite/1`) returns a real,
  working `{engine_module, conn}` pair, driven through `Scry.
  TimeSeries.Executor.run/5` (not `Scry.Core.Executor.run/4` directly)
  so `LAST` genuinely executes: a plain filter, `LAST <duration> OF
  <field>` actually filtering rows, `LAST` combined with a real
  `WHERE` and with `GROUP BY`/an aggregate, `LAST`'s presence or
  absence not changing execution for a query that doesn't use it, and
  the unknown-source error path. Run against every backend via `for`,
  proving `LAST`'s own `DateTime` comparison genuinely works through
  all three -- including `sqlite`, whose own `timestamp` column is
  seeded as a Unix epoch integer specifically so `Scry.Engine.Exqlite.
  WhereTranslator`'s own `DateTime` literal encoding pushes the
  comparison down natively, no decoding wrapper needed. Cross-backend
  agreement on a single query is `parity_test.exs`'s own job, not this
  file's.
  """

  use ExUnit.Case, async: true

  alias Scry.Core.{Cursor, Row}
  alias Scry.Test.TimeSeries.Conn

  @now ~U[2026-01-01 00:15:00Z]

  @metrics [
    %{"region" => "us", "value" => 10, "timestamp" => DateTime.add(@now, -60, :second)},
    %{"region" => "us", "value" => 30, "timestamp" => DateTime.add(@now, -3600, :second)},
    %{"region" => "eu", "value" => 5, "timestamp" => DateTime.add(@now, -60, :second)}
  ]

  defp materialize({:ok, cursor}), do: {:ok, cursor |> Cursor.to_list() |> Enum.map(&to_plain/1)}
  defp materialize({:error, _} = err), do: err

  defp to_plain(%Row{} = row), do: Row.to_map(row)
  defp to_plain(row), do: row

  for {constructor, label} <- [
        in_memory: "Scry.Engine.InMemory",
        ets: "Scry.Engine.ETS",
        sqlite: "Scry.Engine.Exqlite"
      ] do
    describe "#{constructor}/1 (#{label})" do
      setup do
        {engine, conn} = apply(Conn, unquote(constructor), [%{["metrics"] => @metrics}])
        %{engine: engine, conn: conn}
      end

      test "a full pipeline run through scry_time_series's own merged grammar", %{
        engine: engine,
        conn: conn
      } do
        assert {:ok, query} = Scry.TimeSeries.parse(~s(SELECT metrics { value }))

        assert {:ok, rows} =
                 Scry.TimeSeries.Executor.run(query, engine, conn) |> materialize()

        assert Enum.sort(rows) == Enum.sort([%{"value" => 10}, %{"value" => 30}, %{"value" => 5}])
      end

      test "LAST <duration> OF <field> actually filters rows, not just parses", %{
        engine: engine,
        conn: conn
      } do
        assert {:ok, query} =
                 Scry.TimeSeries.parse(~s(SELECT metrics LAST 5m OF timestamp { value }))

        assert {:ok, rows} =
                 Scry.TimeSeries.Executor.run(query, engine, conn, %{}, @now) |> materialize()

        assert Enum.sort(rows) == Enum.sort([%{"value" => 10}, %{"value" => 5}])
      end

      test "LAST combined with a real WHERE clause, executed end to end", %{
        engine: engine,
        conn: conn
      } do
        assert {:ok, query} =
                 Scry.TimeSeries.parse(
                   ~s(SELECT metrics LAST 5m OF timestamp WHERE value > 8 { value })
                 )

        assert {:ok, rows} =
                 Scry.TimeSeries.Executor.run(query, engine, conn, %{}, @now) |> materialize()

        assert rows == [%{"value" => 10}]
      end

      test "LAST combined with GROUP BY and a real aggregate, executed end to end", %{
        engine: engine,
        conn: conn
      } do
        assert {:ok, query} =
                 Scry.TimeSeries.parse(
                   "SELECT metrics LAST 1h OF timestamp GROUP BY region { region, total: sum(value) }"
                 )

        assert {:ok, rows} =
                 Scry.TimeSeries.Executor.run(query, engine, conn, %{}, @now) |> materialize()

        assert Enum.sort(rows) ==
                 Enum.sort([
                   %{"region" => "us", "total" => 40},
                   %{"region" => "eu", "total" => 5}
                 ])
      end

      test "no LAST at all behaves identically through Scry.TimeSeries.Executor and Scry.Core.Executor directly",
           %{engine: engine, conn: conn} do
        assert {:ok, query} = Scry.TimeSeries.parse(~s(SELECT metrics { value }))

        assert {:ok, via_ts_executor} =
                 Scry.TimeSeries.Executor.run(query, engine, conn) |> materialize()

        assert {:ok, via_core_executor} =
                 Scry.Core.Executor.run(query, engine, conn) |> materialize()

        assert via_ts_executor == via_core_executor
      end

      test "execute/3 surfaces an unknown source as an error instead of raising", %{
        engine: engine,
        conn: conn
      } do
        assert {:ok, query} =
                 Scry.TimeSeries.parse(~s(SELECT nonexistent LAST 5m OF timestamp { value }))

        assert {:error, {:query_error, _detail}} =
                 Scry.TimeSeries.Executor.run(query, engine, conn) |> materialize()
      end
    end
  end
end
