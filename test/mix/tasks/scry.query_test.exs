defmodule Mix.Tasks.Scry.QueryTest do
  @moduledoc """
  `Mix.Tasks.Scry.Query` now lives in `scry_core` (a generic, config-
  driven task any project depending on `scry_core` gets for free) --
  this suite exercises it through this package's own `config/
  config.exs`, which points `Scry.Core.QueryTool` at `Scry.TimeSeries.
  parse/1` and `Scry.TimeSeries.Executor.run/5` (not the default `Scry.
  Core`/`Scry.Core.Executor` pair) and registers `Scry.Test.TimeSeries.
  Conn`'s three constructors as named backends -- doubling as the
  end-to-end proof that a kind package with its own execution semantics
  (not just its own grammar) genuinely works through the generic
  design, not just a kind exercising `scry_core`'s own degenerate case
  the way `scry_test_core` does. Covers both ways of supplying a query
  (an argument, a `--file`), both usage errors (neither given, both
  given), a parse error's own formatting (`Ichor.Error.format/1`, not a
  raw struct dump), that `LAST` actually filters rows (not just parses)
  through the configured executor, and `--backend` picking a different
  `Scry.Test.TimeSeries.Conn` constructor (defaulting to `in_memory`)
  without changing the answer. The range form (`LAST <from> TO <to> OF
  <field>`), not the duration form, is what gets exercised here --
  deterministic regardless of the real system clock, unlike a duration
  query against the seed data's own fixed `2026-01-01` timestamps.
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  test "a query argument, run against the default in_memory backend, prints the resulting rows" do
    output =
      capture_io(fn ->
        Mix.Tasks.Scry.Query.run([~s(SELECT cpu_usage WHERE host = "web-1" { value })])
      end)

    assert output =~ "45.2"
    assert output =~ "52.1"
    assert output =~ "48.7"
    refute output =~ "38.9"
  end

  test "several unquoted positional args are joined back into one query" do
    output =
      capture_io(fn ->
        Mix.Tasks.Scry.Query.run(["SELECT", "cpu_usage", "{", "host", "}"])
      end)

    assert output =~ "web-1"
  end

  test "LAST <from> TO <to> OF <field> actually filters rows, not just parses" do
    output =
      capture_io(fn ->
        Mix.Tasks.Scry.Query.run([
          ~s(SELECT cpu_usage LAST 2026-01-01T00:00:00Z TO 2026-01-01T00:00:00Z OF timestamp WHERE host = "web-1" { host, value })
        ])
      end)

    # Only the exact 00:00:00Z sample falls in a range whose own
    # `to` is that same instant -- proves LAST really filtered
    # (00:05:00Z/00:10:00Z would otherwise also come back).
    assert output =~ "45.2"
    refute output =~ "52.1"
    refute output =~ "48.7"
  end

  test "--file reads the query from disk" do
    path =
      Path.join(System.tmp_dir!(), "scry_query_test_#{System.unique_integer([:positive])}.scry")

    File.write!(path, ~s(SELECT http_requests WHERE status_code = 404 { host }))

    try do
      output = capture_io(fn -> Mix.Tasks.Scry.Query.run(["--file", path]) end)
      assert output =~ "web-2"
    after
      File.rm(path)
    end
  end

  test "neither a query nor --file is a clear usage error" do
    assert_raise Mix.Error, ~r/give either a query as an argument or --file PATH/, fn ->
      capture_io(fn -> Mix.Tasks.Scry.Query.run([]) end)
    end
  end

  test "both a query and --file is a clear usage error" do
    assert_raise Mix.Error, ~r/not both/, fn ->
      capture_io(fn -> Mix.Tasks.Scry.Query.run(["SELECT cpu_usage { host }", "--file", "x"]) end)
    end
  end

  test "a parse error is formatted via Ichor.Error.format/1, not a raw struct dump" do
    assert_raise Mix.Error, ~r/^scry\.query failed: (?!%Ichor\.Error)/, fn ->
      capture_io(fn -> Mix.Tasks.Scry.Query.run(["NOT A REAL QUERY"]) end)
    end
  end

  test "--backend sqlite runs the same seed data, LAST included" do
    output =
      capture_io(fn ->
        Mix.Tasks.Scry.Query.run([
          "--backend",
          "sqlite",
          "SELECT cpu_usage LAST 2026-01-01T00:00:00Z TO 2026-01-01T00:00:00Z OF timestamp WHERE host = \"web-1\" { host, value }"
        ])
      end)

    assert output =~ "45.2"
    refute output =~ "52.1"
  end

  test "an unknown --backend is a clear usage error" do
    assert_raise Mix.Error, ~r/unknown --backend bogus/, fn ->
      capture_io(fn ->
        Mix.Tasks.Scry.Query.run(["--backend", "bogus", "SELECT cpu_usage { host }"])
      end)
    end
  end
end
