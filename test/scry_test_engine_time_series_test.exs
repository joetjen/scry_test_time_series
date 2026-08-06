defmodule ScryTestEngineTimeSeriesTest do
  use ExUnit.Case, async: true

  alias ScryTestEngineTimeSeries.Conn

  @metrics [
    %{"region" => "us", "value" => 10},
    %{"region" => "us", "value" => 30},
    %{"region" => "eu", "value" => 5}
  ]

  setup do
    conn = Conn.new(%{["metrics"] => @metrics})
    %{conn: conn}
  end

  test "a full pipeline run through scry_time_series's own merged grammar: query text -> parse -> execute -> real static rows",
       %{conn: conn} do
    assert {:ok, query} = ScryTimeSeries.parse(~s(SELECT metrics LAST 5m { value }))
    assert {:ok, rows} = ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn)

    assert rows == [%{"value" => 10}, %{"value" => 30}, %{"value" => 5}]
  end

  test "LAST combined with a real WHERE clause, executed end to end", %{conn: conn} do
    assert {:ok, query} =
             ScryTimeSeries.parse(~s(SELECT metrics LAST 5m WHERE value > 10 { value }))

    assert {:ok, rows} = ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn)

    assert rows == [%{"value" => 30}]
  end

  test "LAST combined with GROUP BY and a real aggregate, executed end to end", %{conn: conn} do
    assert {:ok, query} =
             ScryTimeSeries.parse(
               "SELECT metrics LAST 1h GROUP BY region { region, total: sum(value) }"
             )

    assert {:ok, rows} = ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn)

    assert Enum.sort(rows) ==
             Enum.sort([
               %{"region" => "us", "total" => 40},
               %{"region" => "eu", "total" => 5}
             ])
  end

  test "LAST is parsed but not (yet) consumed by execution -- present or absent, the same rows come back",
       %{conn: conn} do
    assert {:ok, with_last} = ScryTimeSeries.parse(~s(SELECT metrics LAST 1s { value }))
    assert {:ok, without_last} = ScryTimeSeries.parse(~s(SELECT metrics { value }))

    assert {:ok, rows_with_last} =
             ScryCore.Executor.run(with_last, ScryTestEngineTimeSeries, conn)

    assert {:ok, rows_without_last} =
             ScryCore.Executor.run(without_last, ScryTestEngineTimeSeries, conn)

    assert rows_with_last == rows_without_last
    assert with_last.variant == %{select_ep1a: {:last, 1}}
    assert without_last.variant == %{}
  end

  test "fetch/2 surfaces an unknown source as an error instead of raising", %{conn: conn} do
    assert {:ok, query} = ScryTimeSeries.parse(~s(SELECT nonexistent LAST 5m { value }))

    assert {:error, {:no_such_source, ["nonexistent"]}} =
             ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn)
  end
end
