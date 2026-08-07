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

  test "a full pipeline run through scry_time_series's own merged grammar: query text -> parse -> execute -> real static rows",
       %{conn: conn} do
    assert {:ok, query} = ScryTimeSeries.parse(~s(SELECT metrics { value }))
    assert {:ok, rows} = ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn)

    assert Enum.sort(rows) == Enum.sort([%{"value" => 10}, %{"value" => 30}, %{"value" => 5}])
  end

  test "LAST <duration> OF <field> actually filters rows now, not just parses", %{conn: conn} do
    assert {:ok, query} =
             ScryTimeSeries.parse(~s(SELECT metrics LAST 5m OF timestamp { value }))

    assert {:ok, rows} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn, %{}, @now)

    assert Enum.sort(rows) == Enum.sort([%{"value" => 10}, %{"value" => 5}])
  end

  test "LAST combined with a real WHERE clause, executed end to end", %{conn: conn} do
    assert {:ok, query} =
             ScryTimeSeries.parse(
               ~s(SELECT metrics LAST 5m OF timestamp WHERE value > 8 { value })
             )

    assert {:ok, rows} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn, %{}, @now)

    assert rows == [%{"value" => 10}]
  end

  test "LAST combined with GROUP BY and a real aggregate, executed end to end", %{conn: conn} do
    assert {:ok, query} =
             ScryTimeSeries.parse(
               "SELECT metrics LAST 1h OF timestamp GROUP BY region { region, total: sum(value) }"
             )

    assert {:ok, rows} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn, %{}, @now)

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
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn)

    assert {:ok, via_core_executor} = ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn)
    assert via_ts_executor == via_core_executor
  end

  test "fetch/2 surfaces an unknown source as an error instead of raising", %{conn: conn} do
    assert {:ok, query} =
             ScryTimeSeries.parse(~s(SELECT nonexistent LAST 5m OF timestamp { value }))

    assert {:error, {:no_such_source, ["nonexistent"]}} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn)
  end
end
