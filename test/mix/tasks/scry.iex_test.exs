defmodule Mix.Tasks.Scry.IexTest do
  @moduledoc """
  `mix scry.iex` -- a query only runs once it parses, a leading blank
  line at the primary prompt is a no-op, a blank line mid-buffer forces
  a stuck (never-going-to-parse) query through and shows the real
  error instead of hanging forever, the prompt returns to normal
  afterward for the next query, it parses through `ScryTimeSeries.
  parse/1` (the merged grammar, `LAST <duration>` included), not plain
  `ScryCore.parse/1`, and the `iex -S mix scry.iex` startup hint shows
  under plain `mix test` (no real `iex` session here either). `ExUnit.
  CaptureIO.capture_io/2`'s own `input` argument feeds simulated stdin
  -- `IO.gets/1` sees it exactly as if it were typed, `:eof` once it's
  exhausted. What this suite can't reach at all: real Up/Down arrow-key
  history recall, which needs a genuine pty and OTP's own interactive-
  shell group leader attached to it -- verified separately, by hand,
  against a real pty (not here; `ExUnit.CaptureIO` redirects through a
  `StringIO`, not a tty, so there's no group leader for it to attach to
  regardless of what's fed as input).
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  test "a single-line query executes immediately, no continuation prompt shown" do
    output =
      capture_io(~s(SELECT cpu_usage WHERE host = "web-1" { value }\n), fn ->
        Mix.Tasks.Scry.Iex.run([])
      end)

    assert output =~ "45.2"
    refute output =~ "...> "
  end

  test "a query split across multiple lines only executes once complete" do
    input = "SELECT cpu_usage\nWHERE host = \"web-1\"\n{ value }\n"

    output = capture_io(input, fn -> Mix.Tasks.Scry.Iex.run([]) end)

    assert output =~ "...> "
    assert output =~ "45.2"
  end

  test "a leading blank line at the primary prompt is a no-op, not an error" do
    input = "\n\nSELECT cpu_usage { host }\n"

    output = capture_io(input, fn -> Mix.Tasks.Scry.Iex.run([]) end)

    assert output =~ "web-1"
  end

  test "a query that will never parse sits accumulating until a blank line forces it, then shows the real error and resets" do
    input = "NOT A REAL QUERY\n\nSELECT cpu_usage { host }\n"

    output = capture_io(input, fn -> Mix.Tasks.Scry.Iex.run([]) end)

    assert output =~ "does not match"
    refute output =~ "%Ichor.Error{"
    assert output =~ "web-1"
  end

  test "LAST <duration> parses through the merged grammar (ScryTimeSeries.parse/1)" do
    output =
      capture_io("SELECT cpu_usage LAST 5m { host, value }\n", fn ->
        Mix.Tasks.Scry.Iex.run([])
      end)

    assert output =~ "web-1"
  end

  test "EOF on stdin (Ctrl+D) exits cleanly, no crash" do
    output = capture_io("", fn -> Mix.Tasks.Scry.Iex.run([]) end)

    assert output =~ "scry> "
  end

  test "outside a real iex session, a startup note points at `iex -S mix scry.iex` for history" do
    refute IEx.started?()
    output = capture_io("", fn -> Mix.Tasks.Scry.Iex.run([]) end)

    assert output =~ "iex -S mix scry.iex"
  end
end
