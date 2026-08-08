defmodule Mix.Tasks.Scry.Query do
  @shortdoc "Runs a Scry query against this package's own seed data"

  @moduledoc """
  Runs a query against `Scry.Test.TimeSeries.Conn`'s own prefilled
  dataset (`cpu_usage`/`http_requests`) and prints the resulting rows
  -- for trying the query language out, or spot-checking a specific
  query's own behavior, without writing any Elixir code first. Parses
  through `Scry.TimeSeries.parse/1` and executes through `Scry.
  TimeSeries.Executor.run/5` (not `Scry.Core.parse/1`/`Scry.Core.
  Executor.run/4` directly) -- so `LAST <duration> OF <field>` / `LAST
  <from> TO <to> OF <field>` both parse *and* actually filter rows,
  the same as they would through a real adapter's own `execute/3`. The
  duration form's own trailing window is computed against the real
  current time (`DateTime.utc_now()`, `run/5`'s own default) -- the
  seed data's own timestamps are fixed to `2026-01-01`, so a duration
  query run here will come back empty unless the system clock happens
  to be nearby that date; the range form (an absolute `LAST <from> TO
  <to> OF <field>`) isn't affected by this at all.

      $ mix scry.query "SELECT cpu_usage WHERE host = \\"web-1\\" { value }"
      $ mix scry.query "SELECT cpu_usage LAST 2026-01-01T00:00:00Z TO 2026-01-01T00:10:00Z OF timestamp { value }"
      $ mix scry.query --file path/to/query.scry
      $ mix scry.query --backend sqlite "SELECT cpu_usage LAST 5m OF timestamp { host, value }"

  Exactly one of a query-text argument or `--file` is required; giving
  both, or neither, is a usage error. Several positional arguments
  (unquoted query text, split by the shell) are joined back together
  with a single space -- quoting the whole query is still the more
  reliable habit (`{`/`}` and other punctuation can confuse some
  shells when left unquoted), but this covers the simple case too.

  `--backend` picks which `Scry.Test.TimeSeries.Conn` constructor
  serves the query -- `in_memory` (the default, `Scry.Engine.
  InMemory`, no pushdown), `ets` (`Scry.Engine.ETS` -- no keys declared
  for this dataset, so also a full scan in practice), or `sqlite`
  (plain `Scry.Engine.Exqlite` -- real SQL pushdown for translatable
  predicates, `LAST`'s own `DateTime` comparison pushed down too, bound
  as its own Unix epoch integer -- `Scry.Engine.Exqlite.WhereTranslator`'s
  own moduledoc has the full reasoning). All three share the exact same
  seed data (`Scry.Test.TimeSeries.Seed`), so the same query returns
  the same rows regardless of which one is picked.

  Always runs against the picked backend's own default seed data --
  there's no flag for supplying different data here; write a short
  `.exs` script (`Scry.Test.TimeSeries.Conn.in_memory/1` + `Scry.
  TimeSeries.Executor.run/5`, this package's own `README.md` has the
  shape) for anything needing a different dataset.
  """

  use Mix.Task

  @backends %{
    "in_memory" => &Scry.Test.TimeSeries.Conn.in_memory/0,
    "ets" => &Scry.Test.TimeSeries.Conn.ets/0,
    "sqlite" => &Scry.Test.TimeSeries.Conn.sqlite/0
  }

  @impl Mix.Task
  def run(argv) do
    Mix.Task.run("app.start")

    {switches, args} = OptionParser.parse!(argv, strict: [file: :string, backend: :string])

    with {:ok, source} <- fetch_query_source(switches, args),
         {:ok, {engine, conn}} <- fetch_backend(switches),
         {:ok, query} <- Scry.TimeSeries.parse(source),
         {:ok, cursor} <- Scry.TimeSeries.Executor.run(query, engine, conn),
         {:ok, rows} <- materialize(cursor) do
      IO.inspect(rows, pretty: true, limit: :infinity)
    else
      {:error, reason} -> Mix.raise("scry.query failed: #{format_error(reason)}")
    end
  end

  defp fetch_backend(switches) do
    name = switches[:backend] || "in_memory"

    case Map.fetch(@backends, name) do
      {:ok, constructor} -> {:ok, constructor.()}
      :error -> {:error, "unknown --backend #{name} (expected in_memory, ets, or sqlite)"}
    end
  end

  # `Scry.TimeSeries.Executor.run/5` returns a lazy `Scry.Core.Cursor.t()`
  # now -- this task always wants the full result set, and a lazily-
  # raised `Scry.Core.Executor.QueryError` needs to fold back into the
  # same `{:error, reason}` shape for one shared error-formatting path.
  defp materialize(cursor) do
    {:ok, cursor |> Scry.Core.Cursor.to_list() |> Enum.map(&to_plain_row/1)}
  rescue
    e in Scry.Core.Executor.QueryError -> {:error, e.reason}
  end

  # The `sqlite` backend's own direct pushdown path returns `Scry.
  # Core.Row` values now (real, measured cost avoided for a caller
  # that doesn't need every field of every row -- `Scry.Engine.
  # Exqlite`'s own CHANGELOG.md has the full reasoning) -- converted
  # back to an ordinary map here so this task always prints a
  # human-readable result regardless of `--backend`.
  defp to_plain_row(%Scry.Core.Row{} = row), do: Scry.Core.Row.to_map(row)
  defp to_plain_row(row), do: row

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
