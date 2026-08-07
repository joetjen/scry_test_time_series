defmodule ScryTestEngineTimeSeries.Conn do
  @moduledoc """
  The "connection" `ScryTestEngineTimeSeries.fetch/2` reads from -- not
  a real connection at all, just the static dataset a test supplies.
  Identical in shape to `ScryTestEngineCore.Conn`; not shared/reused
  from that package because nothing about it is time-series-specific
  and depending on `scry_test_engine_core` (a test-only package) from
  this test-only package would be an odd, needless coupling -- named
  `Conn` anyway, matching the connection/config struct every real
  adapter exposes (impl_spec.md §2), so test code and a real adapter's
  own tests read the same way.

  `new/1` starts from whatever you hand it (empty by default); `seed/0`
  starts from `ScryTestEngineTimeSeries.Seed`'s own realistic dataset
  (two metric sources sharing a real `host`/`region` dimension) instead
  -- for exploring or testing without every caller having to
  hand-author its own fixture rows. Both return an ordinary `t()`;
  `seed/0` is not a different kind of connection, just a different
  starting dataset.
  """

  alias ScryTestEngineTimeSeries.Seed

  @typedoc "Keyed by source path (e.g. `[\"metrics\"]`), matching `ScryCore.Query.source`."
  @type data :: %{optional([String.t()]) => [ScryCore.EngineBehaviour.row()]}

  @type t :: %__MODULE__{data: data()}

  defstruct data: %{}

  @doc "Builds a `Conn` from a plain `%{source_path => rows}` map -- empty by default."
  @spec new(data()) :: t()
  def new(data \\ %{}) when is_map(data), do: %__MODULE__{data: data}

  @doc """
  Builds a `Conn` prefilled with `ScryTestEngineTimeSeries.Seed`'s own
  dataset -- `cpu_usage`/`http_requests`, sharing a real `host`/
  `region` dimension across both (see that module's own moduledoc).
  """
  @spec seed() :: t()
  def seed, do: new(Seed.data())
end
