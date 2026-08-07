defmodule Mix.Tasks.Scry.QueryTest do
  @moduledoc """
  `mix scry.query` -- both ways of supplying a query (an argument, a
  `--file`), both usage errors (neither given, both given), a parse
  error's own formatting (`Ichor.Error.format/1`, not a raw struct
  dump), and that it parses through `ScryTimeSeries.parse/1` (the
  merged grammar, `LAST <duration>` included), not plain `ScryCore.
  parse/1`.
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

  test "LAST <duration> parses through the merged grammar (ScryTimeSeries.parse/1)" do
    output =
      capture_io(fn ->
        Mix.Tasks.Scry.Query.run(["SELECT cpu_usage LAST 5m { host, value }"])
      end)

    assert output =~ "web-1"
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
