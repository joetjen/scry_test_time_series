defmodule Scry.Test.TimeSeries.Seed do
  @moduledoc """
  A reasonably large, realistic dataset across two metric sources --
  `cpu_usage`/`http_requests` -- sharing a `host`/`region` tag
  dimension across both (`web-1`/`web-2`/`db-1`, each reporting to
  both metrics), the time-series equivalent of a relational foreign
  key: not a literal reference, but a real dimension two different
  sources can be correlated or compared across (`GROUP BY host`
  spanning both, say), not just a handful of unrelated rows.
  `Scry.Test.TimeSeries.Conn`'s own `in_memory/1`, `ets/1`, and
  `sqlite/1` all load this same dataset by default; this module exists
  on its own so the raw data is independently reusable without needing
  a whole `Conn` for it.

  Not randomly generated and not trying to be exhaustive -- a fixed,
  hand-authored dataset (3 hosts × 3 timestamps each, per metric)
  small enough to reason about in a test's own assertions while still
  large enough that `WHERE`/`GROUP BY` filtering actually filters
  something.

  Timestamps are real `DateTime.t()` values (`~U[...]` sigils), five
  minutes apart, not real "current" times -- this is static fixture
  data, not a live feed. **Real values, not raw ISO 8601 strings, on
  purpose:** `Scry.TimeSeries.Executor`'s own `LAST <duration> OF
  <field>` / `LAST <from> TO <to> OF <field>` (lang_spec.md §8.2)
  compares a row's own timestamp field against a real `DateTime.t()`
  threshold it generates -- a raw, unparsed string there would silently
  make `LAST` filter *nothing* rather than the rows it should
  (`Scry.TimeSeries.Executor`'s own moduledoc has the full mechanics;
  confirmed empirically there, not assumed). A real backend's own
  driver would already hand back a typed value for a genuinely
  timestamp-typed column -- this fixture matches that, the same way any
  other properly-typed source's row data would.
  """

  alias Scry.Core.EngineBehaviour

  @cpu_usage [
    %{
      "host" => "web-1",
      "region" => "us-east",
      "timestamp" => ~U[2026-01-01 00:00:00Z],
      "value" => 45.2
    },
    %{
      "host" => "web-1",
      "region" => "us-east",
      "timestamp" => ~U[2026-01-01 00:05:00Z],
      "value" => 52.1
    },
    %{
      "host" => "web-1",
      "region" => "us-east",
      "timestamp" => ~U[2026-01-01 00:10:00Z],
      "value" => 48.7
    },
    %{
      "host" => "web-2",
      "region" => "us-east",
      "timestamp" => ~U[2026-01-01 00:00:00Z],
      "value" => 38.9
    },
    %{
      "host" => "web-2",
      "region" => "us-east",
      "timestamp" => ~U[2026-01-01 00:05:00Z],
      "value" => 41.3
    },
    %{
      "host" => "web-2",
      "region" => "us-east",
      "timestamp" => ~U[2026-01-01 00:10:00Z],
      "value" => 55.6
    },
    %{
      "host" => "db-1",
      "region" => "us-west",
      "timestamp" => ~U[2026-01-01 00:00:00Z],
      "value" => 72.1
    },
    %{
      "host" => "db-1",
      "region" => "us-west",
      "timestamp" => ~U[2026-01-01 00:05:00Z],
      "value" => 68.4
    },
    %{
      "host" => "db-1",
      "region" => "us-west",
      "timestamp" => ~U[2026-01-01 00:10:00Z],
      "value" => 75.9
    }
  ]

  @http_requests [
    %{
      "host" => "web-1",
      "region" => "us-east",
      "timestamp" => ~U[2026-01-01 00:00:00Z],
      "status_code" => 200,
      "duration_ms" => 45
    },
    %{
      "host" => "web-1",
      "region" => "us-east",
      "timestamp" => ~U[2026-01-01 00:05:00Z],
      "status_code" => 200,
      "duration_ms" => 52
    },
    %{
      "host" => "web-1",
      "region" => "us-east",
      "timestamp" => ~U[2026-01-01 00:10:00Z],
      "status_code" => 500,
      "duration_ms" => 1200
    },
    %{
      "host" => "web-2",
      "region" => "us-east",
      "timestamp" => ~U[2026-01-01 00:00:00Z],
      "status_code" => 200,
      "duration_ms" => 38
    },
    %{
      "host" => "web-2",
      "region" => "us-east",
      "timestamp" => ~U[2026-01-01 00:05:00Z],
      "status_code" => 404,
      "duration_ms" => 12
    },
    %{
      "host" => "web-2",
      "region" => "us-east",
      "timestamp" => ~U[2026-01-01 00:10:00Z],
      "status_code" => 200,
      "duration_ms" => 41
    },
    %{
      "host" => "db-1",
      "region" => "us-west",
      "timestamp" => ~U[2026-01-01 00:00:00Z],
      "status_code" => 200,
      "duration_ms" => 9
    },
    %{
      "host" => "db-1",
      "region" => "us-west",
      "timestamp" => ~U[2026-01-01 00:05:00Z],
      "status_code" => 200,
      "duration_ms" => 11
    },
    %{
      "host" => "db-1",
      "region" => "us-west",
      "timestamp" => ~U[2026-01-01 00:10:00Z],
      "status_code" => 200,
      "duration_ms" => 8
    }
  ]

  @doc "The full seed dataset, in `Scry.Test.TimeSeries.Conn.data()`'s own `%{source_path => rows}` shape."
  @spec data() :: %{optional([String.t()]) => [EngineBehaviour.row()]}
  def data do
    %{
      ["cpu_usage"] => @cpu_usage,
      ["http_requests"] => @http_requests
    }
  end

  @doc "Just the `cpu_usage` rows."
  @spec cpu_usage() :: [EngineBehaviour.row()]
  def cpu_usage, do: @cpu_usage

  @doc """
  Just the `http_requests` rows -- shares the same `host`/`region`
  values as `cpu_usage/0` above, not a foreign key but a real
  dimension both metric sources can be compared across.
  """
  @spec http_requests() :: [EngineBehaviour.row()]
  def http_requests, do: @http_requests

  @doc """
  Deliberately empty -- unlike `scry_test_core`'s own relational
  seed data, neither table here has a single field unique per row
  (`host`/`region` repeat across every timestamp; `Scry.Engine.ETS.
  Conn`'s own key design is single-field-only, and a compound
  `{host, timestamp}` key isn't representable through it yet). `Scry.
  Test.TimeSeries.Conn.ets/1` passes this straight through to `Scry.
  Engine.ETS.Conn.new/2`'s own `keys:` option, so `Scry.Engine.ETS`'s
  own `execute/3` always takes its full-scan fallback against this
  dataset -- a real, honest finding about this design's current
  single-field-key scope, not an oversight.
  """
  @spec keys() :: [{[String.t()], String.t()}]
  def keys, do: []
end
