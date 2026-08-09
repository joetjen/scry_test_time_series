import Config

# Wires this package's own three `Scry.Test.TimeSeries.Conn`
# constructors into `scry_core`'s generic `mix scry.query`/`mix
# scry.iex` -- see `Scry.Core.QueryTool`'s own moduledoc for the full
# config shape. Both `parser:` and `executor:` are required here,
# unlike `scry_test_core`'s own config -- this package's grammar
# (`LAST <duration> OF <field>`/`LAST <from> TO <to> OF <field>`) means
# nothing to the default `Scry.Core`/`Scry.Core.Executor` pair; it
# needs `Scry.TimeSeries`'s own composed grammar and `Scry.TimeSeries.
# Executor.run/5` (resolved here as the real, callable `run/3` Elixir's
# own default-argument arity generation produces).
config :scry_core, :query_tool,
  parser: Scry.TimeSeries,
  executor: {Scry.TimeSeries.Executor, :run},
  default: "in_memory",
  backends: %{
    "in_memory" => {Scry.Test.TimeSeries.Conn, :in_memory},
    "ets" => {Scry.Test.TimeSeries.Conn, :ets},
    "sqlite" => {Scry.Test.TimeSeries.Conn, :sqlite}
  }
