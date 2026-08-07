defmodule ScryTestEngineTimeSeries do
  @moduledoc """
  A static, in-memory implementation of `ScryCore.EngineBehaviour` --
  for testing the composition/execution pipeline of a real kind end to
  end (`ScryTimeSeries`'s merged grammar → `ScryTimeSeries.Actions` →
  `%ScryCore.Query{}` → `ScryTimeSeries.Executor`/`ScryCore.Executor`),
  against real data that never leaves the test process, instead of a
  real external store.

  `ScryCore.EngineBehaviour.fetch/2` only ever receives a `conn` and a
  `source` path -- never the query, so never `query.variant` -- the
  same "core's own executor never reads `variant`" design
  `ScryCore.Executor`'s own moduledoc already documents, and this
  engine's own `fetch/2` below mirrors exactly. `LAST` still filters
  rows correctly when run through `ScryTimeSeries.Executor.run/5`
  (not `ScryCore.Executor.run/4` directly) -- that module lowers
  `query.variant.select_ep1a` into an ordinary predicate *before*
  `fetch/2` is ever called, so this engine (like any real adapter's
  own `fetch/2` would) never needs to know `LAST` exists at all. Not
  for production use — see `scry_core`'s own `ScryCore.EngineBehaviour`
  for why a real adapter needs more than this (pushdown, a genuine
  connection, ...).

  ## Usage

      conn = ScryTestEngineTimeSeries.Conn.new(%{
        ["metrics"] => [%{"value" => 42, "timestamp" => ~U[2026-01-01 00:00:00Z]}]
      })

      {:ok, query} = ScryTimeSeries.parse(~s(SELECT metrics LAST 5m OF timestamp { value }))

      {:ok, cursor} =
        ScryTimeSeries.Executor.run(query, ScryTestEngineTimeSeries, conn, %{}, ~U[2026-01-01 00:02:00Z])

      rows = ScryCore.Cursor.to_list(cursor)
  """

  @behaviour ScryCore.EngineBehaviour

  alias ScryTestEngineTimeSeries.Conn

  @impl true
  def fetch(%Conn{data: data}, source) do
    case Map.fetch(data, source) do
      {:ok, rows} -> {:ok, rows}
      :error -> {:error, {:no_such_source, source}}
    end
  end
end
