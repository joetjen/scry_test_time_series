defmodule Mix.Tasks.Scry.IexTest do
  @moduledoc """
  `Mix.Tasks.Scry.Iex` now lives in `scry_core` (a generic, config-
  driven task any project depending on `scry_core` gets for free) --
  this suite exercises it through this package's own `config/
  config.exs`, which points `Scry.Core.QueryTool` at `Scry.TimeSeries.
  parse/1` and `Scry.TimeSeries.Executor.run/5` (not the default `Scry.
  Core`/`Scry.Core.Executor` pair) and registers `Scry.Test.TimeSeries.
  Conn`'s three constructors as named backends. Covers: a query only
  runs once it parses, a leading blank line at the primary prompt is a
  no-op, a blank line mid-buffer forces a stuck (never-going-to-parse)
  query through and shows the real error instead of hanging forever,
  the prompt returns to normal afterward for the next query, `LAST`
  actually filters rows through the configured executor, and the `iex
  -S mix scry.iex` startup hint shows under plain `mix test` (no real
  `iex` session here either). `ExUnit.CaptureIO.capture_io/2`'s own
  `input` argument feeds simulated stdin -- `IO.gets/1` sees it exactly
  as if it were typed, `:eof` once it's exhausted. What this suite
  can't reach at all: real Up/Down arrow-key history recall, which
  needs a genuine pty and OTP's own interactive-shell group leader
  attached to it -- verified separately, by hand, against a real pty
  (not here; `ExUnit.CaptureIO` redirects through a `StringIO`, not a
  tty, so there's no group leader for it to attach to regardless of
  what's fed as input).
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

  test "LAST <from> TO <to> OF <field> actually filters rows, not just parses" do
    query =
      ~s(SELECT cpu_usage LAST 2026-01-01T00:00:00Z TO 2026-01-01T00:00:00Z OF timestamp WHERE host = "web-1" { host, value }\n)

    output = capture_io(query, fn -> Mix.Tasks.Scry.Iex.run([]) end)

    # Only the exact 00:00:00Z sample falls in a range whose own `to`
    # is that same instant -- proves LAST really filtered (00:05:00Z/
    # 00:10:00Z would otherwise also come back).
    assert output =~ "45.2"
    refute output =~ "52.1"
    refute output =~ "48.7"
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

  test "--backend ets serves the same seed data as the default in_memory backend" do
    output =
      capture_io(~s(SELECT cpu_usage WHERE host = "web-1" { value }\n), fn ->
        Mix.Tasks.Scry.Iex.run(["--backend", "ets"])
      end)

    assert output =~ "45.2"
  end

  test "an unknown --backend is a clear usage error, before the prompt ever starts" do
    assert_raise Mix.Error, ~r/unknown --backend bogus/, fn ->
      capture_io(fn -> Mix.Tasks.Scry.Iex.run(["--backend", "bogus"]) end)
    end
  end
end
