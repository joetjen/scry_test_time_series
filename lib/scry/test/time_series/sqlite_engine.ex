defmodule Scry.Test.TimeSeries.SqliteEngine do
  @moduledoc """
  A thin decoding wrapper around `Scry.Engine.Exqlite`, specific to
  this package's own time-series seed data. SQLite has no native
  timestamp type, so `Scry.Engine.Exqlite`'s own `fetch/2` (correctly,
  for a schema-agnostic package -- it has no way to know which TEXT
  column is "really" a timestamp) hands back whatever raw string is
  stored for a `"timestamp"` field, not a real `DateTime.t()`. `Scry.
  TimeSeries.Executor`'s own `LAST` needs a real `DateTime.t()` to
  compare against -- a raw string there silently filters *nothing*
  rather than the rows it should (`Scry.TimeSeries.Executor`'s own
  moduledoc has the full mechanics; `Scry.Test.TimeSeries.Seed`'s own
  moduledoc restates it for this package specifically). This module
  exists so `Scry.Test.TimeSeries.Conn.sqlite/1`'s own dataset behaves
  like a genuinely timestamp-typed source would -- the same decoding
  step any real database driver already performs for a native
  timestamp column, done here explicitly because SQLite itself has no
  such native type to decode.

  `fetch/3` is deliberately not implemented: `Scry.TimeSeries.Executor`
  always lowers `LAST` into an ordinary predicate carrying a real
  `DateTime.t()` value before any engine ever sees it, and `Scry.
  Engine.Exqlite.WhereTranslator` never pushes a non-string/integer/
  float value down (that module's own moduledoc has the reasoning) --
  so a `fetch/3` here would never actually get to push anything down
  for the one predicate shape this package's own queries generate, and
  would just be unused surface.
  """

  @behaviour Scry.Core.EngineBehaviour

  @impl true
  def fetch(conn, source) do
    with {:ok, stream} <- Scry.Engine.Exqlite.fetch(conn, source) do
      {:ok, Stream.map(stream, &decode_timestamp/1)}
    end
  end

  defp decode_timestamp(%{"timestamp" => timestamp} = row) when is_binary(timestamp) do
    case DateTime.from_iso8601(timestamp) do
      {:ok, datetime, _utc_offset} -> %{row | "timestamp" => datetime}
      {:error, _reason} -> row
    end
  end

  defp decode_timestamp(row), do: row
end
