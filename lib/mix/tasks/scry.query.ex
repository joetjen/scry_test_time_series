defmodule Mix.Tasks.Scry.Query do
  @shortdoc "Runs a Scry query against this package's own seed data"

  @moduledoc """
  Runs a query against `ScryTestEngineTimeSeries.Conn.seed/0`'s own
  prefilled dataset (`cpu_usage`/`http_requests`) and prints the
  resulting rows -- for trying the query language out, or spot-
  checking a specific query's own behavior, without writing any Elixir
  code first. Parses through `ScryTimeSeries.parse/1` and executes
  through `ScryTimeSeries.Executor.run/5` (not `ScryCore.parse/1`/
  `ScryCore.Executor.run/4` directly) -- so `LAST <duration> OF <field>`
  / `LAST <from> TO <to> OF <field>` both parse *and* actually filter
  rows, the same as they would through this package's own `fetch/2`.
  The duration form's own trailing window is computed against the real
  current time (`DateTime.utc_now()`, `run/5`'s own default) -- the
  seed data's own timestamps are fixed to `2026-01-01`, so a duration
  query run here will come back empty unless the system clock happens
  to be nearby that date; the range form (an absolute `LAST <from> TO
  <to> OF <field>`) isn't affected by this at all.

      $ mix scry.query "SELECT cpu_usage WHERE host = \\"web-1\\" { value }"
      $ mix scry.query "SELECT cpu_usage LAST 2026-01-01T00:00:00Z TO 2026-01-01T00:10:00Z OF timestamp { value }"
      $ mix scry.query --file path/to/query.scry

  Exactly one of a query-text argument or `--file` is required; giving
  both, or neither, is a usage error. Several positional arguments
  (unquoted query text, split by the shell) are joined back together
  with a single space -- quoting the whole query is still the more
  reliable habit (`{`/`}` and other punctuation can confuse some
  shells when left unquoted), but this covers the simple case too.

  Always runs against `Conn.seed/0` -- there's no flag for supplying
  different data here; write a short `.exs` script (`Conn.new/1` +
  `ScryTimeSeries.Executor.run/5`, this package's own `README.md` has
  the shape) for anything needing a different dataset.
  """

  use Mix.Task

  @impl Mix.Task
  def run(argv) do
    Mix.Task.run("app.start")

    {switches, args} = OptionParser.parse!(argv, strict: [file: :string])

    with {:ok, source} <- fetch_query_source(switches, args),
         {:ok, query} <- ScryTimeSeries.parse(source),
         {:ok, cursor} <-
           ScryTimeSeries.Executor.run(
             query,
             ScryTestEngineTimeSeries,
             ScryTestEngineTimeSeries.Conn.seed()
           ),
         {:ok, rows} <- materialize(cursor) do
      IO.inspect(rows, pretty: true, limit: :infinity)
    else
      {:error, reason} -> Mix.raise("scry.query failed: #{format_error(reason)}")
    end
  end

  # `ScryTimeSeries.Executor.run/5` returns a lazy `ScryCore.Cursor.t()`
  # now -- this task always wants the full result set, and a lazily-
  # raised `ScryCore.Executor.QueryError` needs to fold back into the
  # same `{:error, reason}` shape for one shared error-formatting path.
  defp materialize(cursor) do
    {:ok, ScryCore.Cursor.to_list(cursor)}
  rescue
    e in ScryCore.Executor.QueryError -> {:error, e.reason}
  end

  defp fetch_query_source(switches, args) do
    case {switches[:file], args} do
      {nil, []} ->
        {:error, "give either a query as an argument or --file PATH"}

      {nil, args} ->
        {:ok, Enum.join(args, " ")}

      {path, []} ->
        read_file(path)

      {_path, _args} ->
        {:error, "give either a query as an argument or --file PATH, not both"}
    end
  end

  defp read_file(path) do
    case File.read(path) do
      {:ok, contents} -> {:ok, contents}
      {:error, reason} -> {:error, "could not read #{path}: #{:file.format_error(reason)}"}
    end
  end

  # A parse failure is one (or a list of) %Ichor.Error{} -- formatted
  # via its own format/1 (ichor_runtime, a real runtime dependency
  # already) the same way `mix ichor.gen`'s own error path does, rather
  # than dumping the raw struct. Anything else (an execution-time
  # error, e.g. `{:no_such_source, ...}`) falls back to `inspect/1`.
  defp format_error(%Ichor.Error{} = error), do: Ichor.Error.format(error)

  defp format_error(errors) when is_list(errors) do
    Enum.map_join(errors, "\n", fn
      %Ichor.Error{} = error -> Ichor.Error.format(error)
      other -> inspect(other)
    end)
  end

  defp format_error(other), do: inspect(other)
end
