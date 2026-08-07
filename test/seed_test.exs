defmodule ScryTestEngineTimeSeries.SeedTest do
  @moduledoc """
  `ScryTestEngineTimeSeries.Conn.seed/0` -- confirms the prefilled
  dataset (`ScryTestEngineTimeSeries.Seed`) is real, queryable data,
  not just present-but-inert fixture rows. Two metric sources sharing
  a real `host`/`region` dimension, so `GROUP BY host`/an aggregate
  actually has more than one distinct group to produce. Runs through
  `ScryTimeSeries.Executor.run/5` (not `ScryCore.Executor.run/4`
  directly) throughout -- the intended entry point now that `LAST`
  actually executes.
  """

  use ExUnit.Case, async: true

  alias ScryTestEngineTimeSeries.{Conn, Seed}

  setup do
    %{conn: Conn.seed()}
  end

  # `ScryTimeSeries.Executor.run/5` returns a lazy `ScryCore.Cursor.t()`
  # now, not `{:ok, [row()]}` -- drains it back to this suite's own
  # long-established shape.
  defp materialize({:ok, cursor}), do: {:ok, ScryCore.Cursor.to_list(cursor)}

  test "seed/0 is prefilled -- no data has to be supplied to get real rows back", %{conn: conn} do
    assert {:ok, query} = ScryTimeSeries.parse("SELECT cpu_usage { host }")

    assert {:ok, rows} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn) |> materialize()

    assert length(rows) == length(Seed.cpu_usage())
  end

  test "a plain WHERE filter over cpu_usage", %{conn: conn} do
    assert {:ok, query} =
             ScryTimeSeries.parse(~s(SELECT cpu_usage WHERE host = "web-1" { value }))

    assert {:ok, rows} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn) |> materialize()

    assert rows == [%{"value" => 45.2}, %{"value" => 52.1}, %{"value" => 48.7}]
  end

  test "GROUP BY + an aggregate over http_requests, real durations averaged per host", %{
    conn: conn
  } do
    assert {:ok, query} =
             ScryTimeSeries.parse(
               "SELECT http_requests GROUP BY host { host, avg_ms: avg(duration_ms) }"
             )

    assert {:ok, rows} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn) |> materialize()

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
             ScryTimeSeries.Executor.run(cpu_query, ScryTestEngineTimeSeries, conn)
             |> materialize()

    assert {:ok, [%{"region" => http_region} | _]} =
             ScryTimeSeries.Executor.run(http_query, ScryTestEngineTimeSeries, conn)
             |> materialize()

    assert cpu_region == http_region
  end

  test "LAST <duration> OF <field> actually filters the seed data's own source, not just parses",
       %{conn: conn} do
    now = ~U[2026-01-01 00:12:00Z]

    assert {:ok, query} =
             ScryTimeSeries.parse("SELECT cpu_usage LAST 5m OF timestamp { host, value }")

    assert query.variant == %{select_ep1a: {:last, {:duration, 300}, "timestamp"}}

    assert {:ok, rows} =
             ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn, %{}, now)
             |> materialize()

    # Only each host's own 00:10:00Z sample falls within the trailing
    # 5 minutes of 00:12:00Z -- the 00:00:00Z/00:05:00Z ones don't.
    assert Enum.sort(rows) ==
             Enum.sort([
               %{"host" => "web-1", "value" => 48.7},
               %{"host" => "web-2", "value" => 55.6},
               %{"host" => "db-1", "value" => 75.9}
             ])
  end

  test "new/1 is unaffected -- still empty by default, custom data still works exactly as before" do
    assert Conn.new().data == %{}
    assert Conn.new(%{["x"] => [%{"a" => 1}]}).data == %{["x"] => [%{"a" => 1}]}
  end
end
