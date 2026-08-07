defmodule Scry.Test.TimeSeries.ParityTest do
  @moduledoc """
  The genuine, automated proof the whole pushdown design rests on: the
  same query, run against all three `Scry.Test.TimeSeries.Conn`
  backends (`in_memory/0` -- no pushdown at all, always correct by
  construction; `ets/0` -- no keys declared for this dataset, so also
  a full scan in practice; `sqlite/0` -- real SQL pushdown for
  translatable predicates, `Scry.Test.TimeSeries.SqliteEngine`'s own
  `DateTime` decoding for everything else), produces *exactly* the
  same rows -- including `LAST`, proving `Scry.Test.TimeSeries.
  SqliteEngine`'s own decoding step genuinely makes a `DateTime`-based
  comparison work through SQLite, not just through the two backends
  that store real Elixir terms natively.

  Covers a plain filter, `GROUP BY` + an aggregate, and `LAST
  <duration> OF <field>` actually filtering rows -- the same
  representative spread `seed_test.exs` already covers for the
  in-memory backend alone, now cross-checked against the other two.
  """

  use ExUnit.Case, async: true

  alias Scry.Core.Cursor
  alias Scry.Test.TimeSeries.Conn

  @now ~U[2026-01-01 00:12:00Z]

  defp materialize({:ok, cursor}), do: {:ok, Cursor.to_list(cursor)}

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

  test "GROUP BY host + an aggregate over http_requests" do
    query = "SELECT http_requests GROUP BY host { host, avg_ms: avg(duration_ms) }"

    result = assert_parity(query, & &1["host"])

    by_host = Map.new(result, fn %{"host" => host, "avg_ms" => avg} -> {host, avg} end)
    assert by_host["db-1"] == Scry.Core.Rational.new(28, 3)
    assert by_host["web-1"] == Scry.Core.Rational.new(1297, 3)
    assert by_host["web-2"] == Scry.Core.Rational.new(91, 3)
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
