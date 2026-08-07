defmodule Mix.Tasks.Scry.QueryTest do
  @moduledoc """
  `mix scry.query` -- both ways of supplying a query (an argument, a
  `--file`), both usage errors (neither given, both given), a parse
  error's own formatting (`Ichor.Error.format/1`, not a raw struct
  dump), and that it parses through `ScryTimeSeries.parse/1` and
  executes through `ScryTimeSeries.Executor.run/5` (the merged
  grammar, `LAST` actually filtering rows included), not plain
  `ScryCore.parse/1`/`ScryCore.Executor.run/4`. The range form (`LAST
  <from> TO <to> OF <field>`), not the duration form, is what gets
  exercised here -- deterministic regardless of the real system clock,
  unlike a duration query against the seed data's own fixed `2026-01-01`
  timestamps.
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  test "a query argument, run against Conn.seed/0, prints the resulting rows" do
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
end
