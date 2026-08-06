defmodule ScryTestEngineTimeSeries do
  @moduledoc """
  A static, in-memory implementation of `ScryCore.EngineBehaviour` --
  for testing the composition/execution pipeline of a real kind end to
  end (`ScryTimeSeries`'s merged grammar → `ScryTimeSeries.Actions` →
  `%ScryCore.Query{}` → `ScryCore.Executor`), against real data that
  never leaves the test process, instead of a real external store.

  `ScryCore.EngineBehaviour.fetch/2` only ever receives a `conn` and a
  `source` path -- never the query, so never `query.variant` -- the
  same "core's own executor never reads `variant`" design
  `ScryCore.Executor`'s own moduledoc already documents. That means
  this engine, like `ScryCore.Executor` itself, does not filter rows by
  `LAST <duration>`; a query using it still executes correctly end to
  end, with `LAST` parsed into `query.variant.select_ep1a` but not
  (yet) consumed by anything -- the same "parsed, not yet consumed"
  posture `scry_time_series`'s own README/CHANGELOG already scope
  `LAST` to. Actually executing `LAST` needs a kind-specific execution
  layer that reads `query.variant` before or around
  `ScryCore.Executor.run/3` -- real, separate design work, not
  something a fake test engine can stand in for. Not for production
  use — see `scry_core`'s own `ScryCore.EngineBehaviour` for why a real
  adapter needs more than this (pushdown, a genuine connection, ...).

  ## Usage

      conn = ScryTestEngineTimeSeries.Conn.new(%{
        ["metrics"] => [%{"value" => 42}]
      })

      {:ok, query} = ScryTimeSeries.parse(~s(SELECT metrics LAST 5m { value }))
      ScryCore.Executor.run(query, ScryTestEngineTimeSeries, conn)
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
