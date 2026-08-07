defmodule ScryTestEngineTimeSeries.SeedTest do
  @moduledoc """
  `ScryTestEngineTimeSeries.Conn.seed/0` -- confirms the prefilled
  dataset (`ScryTestEngineTimeSeries.Seed`) is real, queryable data,
  not just present-but-inert fixture rows. Two metric sources sharing
  a real `host`/`region` dimension, so `GROUP BY host`/an aggregate
  actually has more than one distinct group to produce.
  """

  use ExUnit.Case, async: true

  alias ScryTestEngineTimeSeries.{Conn, Seed}

  setup do
    %{conn: Conn.seed()}
  end

  test "seed/0 is prefilled -- no data has to be supplied to get real rows back", %{conn: conn} do
    assert {:ok, query} = ScryTimeSeries.parse("SELECT cpu_usage { host }")
    assert {:ok, rows} = ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn)
    assert length(rows) == length(Seed.cpu_usage())
  end

  test "a plain WHERE filter over cpu_usage", %{conn: conn} do
    assert {:ok, query} =
             ScryTimeSeries.parse(~s(SELECT cpu_usage WHERE host = "web-1" { value }))

    assert {:ok, rows} = ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn)
    assert rows == [%{"value" => 45.2}, %{"value" => 52.1}, %{"value" => 48.7}]
  end

  test "GROUP BY + an aggregate over http_requests, real durations averaged per host", %{
    conn: conn
  } do
    assert {:ok, query} =
             ScryTimeSeries.parse(
               "SELECT http_requests GROUP BY host { host, avg_ms: avg(duration_ms) }"
             )

    assert {:ok, rows} = ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn)

    by_host = Map.new(rows, fn %{"host" => host, "avg_ms" => avg} -> {host, avg} end)

    assert by_host["db-1"] == ScryCore.Rational.new(28, 3)
    assert by_host["web-1"] == ScryCore.Rational.new(1297, 3)
    assert by_host["web-2"] == ScryCore.Rational.new(91, 3)
  end

  test "cpu_usage and http_requests share a real host/region dimension, not just coincidentally overlapping strings",
       %{conn: conn} do
    assert Seed.cpu_usage() |> Enum.map(& &1["host"]) |> Enum.uniq() |> Enum.sort() ==
             Seed.http_requests() |> Enum.map(& &1["host"]) |> Enum.uniq() |> Enum.sort()

    assert {:ok, cpu_query} =
             ScryTimeSeries.parse(~s(SELECT cpu_usage WHERE host = "db-1" { region }))

    assert {:ok, http_query} =
             ScryTimeSeries.parse(~s(SELECT http_requests WHERE host = "db-1" { region }))

    assert {:ok, [%{"region" => cpu_region} | _]} =
             ScryCore.Executor.run(cpu_query, ScryTestEngineTimeSeries, conn)

    assert {:ok, [%{"region" => http_region} | _]} =
             ScryCore.Executor.run(http_query, ScryTestEngineTimeSeries, conn)

    assert cpu_region == http_region
  end

  test "LAST <duration> parses through the merged grammar against the seed data's own source",
       %{conn: conn} do
    assert {:ok, query} = ScryTimeSeries.parse("SELECT cpu_usage LAST 5m { host, value }")
    assert query.variant == %{select_ep1a: {:last, 300}}

    # LAST isn't executed yet (see scry_time_series's own README/CHANGELOG) --
    # present or absent, the same rows come back.
    assert {:ok, with_last} = ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn)
    assert {:ok, without_last_query} = ScryTimeSeries.parse("SELECT cpu_usage { host, value }")

    assert {:ok, without_last} =
             ScryCore.Executor.run(without_last_query, ScryTestEngineTimeSeries, conn)

    assert with_last == without_last
  end

  test "new/1 is unaffected -- still empty by default, custom data still works exactly as before" do
    assert Conn.new().data == %{}
    assert Conn.new(%{["x"] => [%{"a" => 1}]}).data == %{["x"] => [%{"a" => 1}]}
  end
end
