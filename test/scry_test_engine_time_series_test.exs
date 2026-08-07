defmodule ScryTestEngineTimeSeriesTest do
  use ExUnit.Case, async: true

  alias ScryTestEngineTimeSeries.Conn

  @now ~U[2026-01-01 00:15:00Z]

  @metrics [
    %{"region" => "us", "value" => 10, "timestamp" => DateTime.add(@now, -60, :second)},
    %{"region" => "us", "value" => 30, "timestamp" => DateTime.add(@now, -3600, :second)},
    %{"region" => "eu", "value" => 5, "timestamp" => DateTime.add(@now, -60, :second)}
  ]

  setup do
    conn = Conn.new(%{["metrics"] => @metrics})
    %{conn: conn}
  end

  # `ScryTimeSeries.Executor.run/5`/`ScryCore.Executor.run/4` return a
  # lazy `ScryCore.Cursor.t()` now, not `{:ok, [row()]}` -- drains it
  # back to this suite's own long-established shape.
  defp materialize({:ok, cursor}), do: {:ok, ScryCore.Cursor.to_list(cursor)}
  defp materialize({:error, _} = err), do: err

  test "a full pipeline run through scry_time_series's own merged grammar: query text -> parse -> execute -> real static rows",
       %{conn: conn} do
    assert {:ok, query} = ScryTimeSeries.parse(~s(SELECT metrics { value }))

    assert {:ok, rows} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn) |> materialize()

    assert Enum.sort(rows) == Enum.sort([%{"value" => 10}, %{"value" => 30}, %{"value" => 5}])
  end

  test "LAST <duration> OF <field> actually filters rows now, not just parses", %{conn: conn} do
    assert {:ok, query} =
             ScryTimeSeries.parse(~s(SELECT metrics LAST 5m OF timestamp { value }))

    assert {:ok, rows} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn, %{}, @now)
             |> materialize()

    assert Enum.sort(rows) == Enum.sort([%{"value" => 10}, %{"value" => 5}])
  end

  test "LAST combined with a real WHERE clause, executed end to end", %{conn: conn} do
    assert {:ok, query} =
             ScryTimeSeries.parse(
               ~s(SELECT metrics LAST 5m OF timestamp WHERE value > 8 { value })
             )

    assert {:ok, rows} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn, %{}, @now)
             |> materialize()

    assert rows == [%{"value" => 10}]
  end

  test "LAST combined with GROUP BY and a real aggregate, executed end to end", %{conn: conn} do
    assert {:ok, query} =
             ScryTimeSeries.parse(
               "SELECT metrics LAST 1h OF timestamp GROUP BY region { region, total: sum(value) }"
             )

    assert {:ok, rows} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn, %{}, @now)
             |> materialize()

    assert Enum.sort(rows) ==
             Enum.sort([
               %{"region" => "us", "total" => 40},
               %{"region" => "eu", "total" => 5}
             ])
  end

  test "no LAST at all behaves identically through ScryTimeSeries.Executor and ScryCore.Executor directly",
       %{conn: conn} do
    assert {:ok, query} = ScryTimeSeries.parse(~s(SELECT metrics { value }))

    assert {:ok, via_ts_executor} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn) |> materialize()

    assert {:ok, via_core_executor} =
             ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn) |> materialize()

    assert via_ts_executor == via_core_executor
  end

  test "fetch/2 surfaces an unknown source as an error instead of raising", %{conn: conn} do
    assert {:ok, query} =
             ScryTimeSeries.parse(~s(SELECT nonexistent LAST 5m OF timestamp { value }))

    assert {:error, {:no_such_source, ["nonexistent"]}} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn) |> materialize()
  end
end
