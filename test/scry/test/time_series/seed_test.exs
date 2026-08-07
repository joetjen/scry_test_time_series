defmodule Scry.Test.TimeSeries.SeedTest do
  @moduledoc """
  `Scry.Test.TimeSeries.Conn.in_memory/0`'s own default dataset
  (`Scry.Test.TimeSeries.Seed`) -- confirms it's real, queryable data,
  not just present-but-inert fixture rows. Two metric sources sharing
  a real `host`/`region` dimension, so `GROUP BY host`/an aggregate
  actually has more than one distinct group to produce. Runs through
  `Scry.TimeSeries.Executor.run/5` (not `Scry.Core.Executor.run/4`
  directly) throughout -- the intended entry point now that `LAST`
  actually executes. Run against the in-memory backend specifically;
  `parity_test.exs` is where the same queries get run against all
  three backends and compared.
  """

  use ExUnit.Case, async: true

  alias Scry.Core.Cursor
  alias Scry.Test.TimeSeries.{Conn, Seed}

  setup do
    {engine, conn} = Conn.in_memory()
    %{engine: engine, conn: conn}
  end

  # `Scry.TimeSeries.Executor.run/5` returns a lazy `Scry.Core.Cursor.t()`
  # now, not `{:ok, [row()]}` -- drains it back to this suite's own
  # long-established shape.
  defp materialize({:ok, cursor}), do: {:ok, Cursor.to_list(cursor)}

  test "in_memory/0 is prefilled -- no data has to be supplied to get real rows back", %{
    engine: engine,
    conn: conn
  } do
    assert {:ok, query} = Scry.TimeSeries.parse("SELECT cpu_usage { host }")
    assert {:ok, rows} = Scry.TimeSeries.Executor.run(query, engine, conn) |> materialize()
    assert length(rows) == length(Seed.cpu_usage())
  end

  test "a plain WHERE filter over cpu_usage", %{engine: engine, conn: conn} do
    assert {:ok, query} =
             Scry.TimeSeries.parse(~s(SELECT cpu_usage WHERE host = "web-1" { value }))

    assert {:ok, rows} = Scry.TimeSeries.Executor.run(query, engine, conn) |> materialize()
    assert rows == [%{"value" => 45.2}, %{"value" => 52.1}, %{"value" => 48.7}]
  end

  test "GROUP BY + an aggregate over http_requests, real durations averaged per host", %{
    engine: engine,
    conn: conn
  } do
    assert {:ok, query} =
             Scry.TimeSeries.parse(
               "SELECT http_requests GROUP BY host { host, avg_ms: avg(duration_ms) }"
             )

    assert {:ok, rows} = Scry.TimeSeries.Executor.run(query, engine, conn) |> materialize()

    by_host = Map.new(rows, fn %{"host" => host, "avg_ms" => avg} -> {host, avg} end)

    assert by_host["db-1"] == Scry.Core.Rational.new(28, 3)
    assert by_host["web-1"] == Scry.Core.Rational.new(1297, 3)
    assert by_host["web-2"] == Scry.Core.Rational.new(91, 3)
  end

  test "cpu_usage and http_requests share a real host/region dimension, not just coincidentally overlapping strings",
       %{engine: engine, conn: conn} do
    assert Seed.cpu_usage() |> Enum.map(& &1["host"]) |> Enum.uniq() |> Enum.sort() ==
             Seed.http_requests() |> Enum.map(& &1["host"]) |> Enum.uniq() |> Enum.sort()

    assert {:ok, cpu_query} =
             Scry.TimeSeries.parse(~s(SELECT cpu_usage WHERE host = "db-1" { region }))

    assert {:ok, http_query} =
             Scry.TimeSeries.parse(~s(SELECT http_requests WHERE host = "db-1" { region }))

    assert {:ok, [%{"region" => cpu_region} | _]} =
             Scry.TimeSeries.Executor.run(cpu_query, engine, conn) |> materialize()

    assert {:ok, [%{"region" => http_region} | _]} =
             Scry.TimeSeries.Executor.run(http_query, engine, conn) |> materialize()

    assert cpu_region == http_region
  end

  test "LAST <duration> OF <field> actually filters the seed data's own source, not just parses",
       %{engine: engine, conn: conn} do
    now = ~U[2026-01-01 00:12:00Z]

    assert {:ok, query} =
             Scry.TimeSeries.parse("SELECT cpu_usage LAST 5m OF timestamp { host, value }")

    assert query.variant == %{select_ep1a: {:last, {:duration, 300}, "timestamp"}}

    assert {:ok, rows} =
             Scry.TimeSeries.Executor.run(query, engine, conn, %{}, now) |> materialize()

    # Only each host's own 00:10:00Z sample falls within the trailing
    # 5 minutes of 00:12:00Z -- the 00:00:00Z/00:05:00Z ones don't.
    assert Enum.sort(rows) ==
             Enum.sort([
               %{"host" => "web-1", "value" => 48.7},
               %{"host" => "web-2", "value" => 55.6},
               %{"host" => "db-1", "value" => 75.9}
             ])
  end
end
