defmodule Scry.Test.TimeSeries.MixProject do
  use Mix.Project

  @version "0.1.0"

  # `mix precommit` includes `test` as a step; without this, Mix runs
  # the whole alias chain (including `mix test`) in :dev, and `mix test`
  # itself refuses to run outside :test when invoked as a sub-task
  # rather than the top-level command.
  def cli do
    [preferred_envs: [precommit: :test]]
  end

  def project do
    [
      app: :scry_test_time_series,
      version: @version,
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description: description(),
      package: package(),
      name: "Scry.Test.TimeSeries",
      docs: docs(),
      aliases: aliases(),
      test_coverage: [tool: ExCoveralls],
      # :iex -- `mix scry.iex`'s own `IEx.started?/0` check needs
      # Dialyzer's own PLT to know the function exists. Deliberately
      # *not* also in `extra_applications` below -- confirmed
      # empirically that starting the `:iex` OTP application (which
      # declaring it there would trigger, via `Mix.Task.run(
      # "app.start")`) flips `IEx.started?/0` to `true` all by itself,
      # with no real interactive session involved at all, defeating
      # the whole point of checking it. `IEx`'s own module is already
      # on the code path without starting its application (part of
      # the Elixir installation itself), so no `extra_applications`
      # entry is needed for the call to actually work at runtime.
      dialyzer: [plt_add_apps: [:mix, :iex]]
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      # === SCRY CORE / SCRY TIME SERIES ===
      # Local path dependencies, not Hex version constraints, since
      # neither is published to Hex yet. Both are real dependencies, not
      # test-only: this package parses query text through the merged
      # core+time-series grammar via Scry.TimeSeries.parse/1 and drives
      # Scry.TimeSeries.Executor.run/5 directly. Switch both to `~> x.y`
      # Hex requirements once published (this repo's own
      # dependency-versions convention).
      {:scry_core, path: "../scry_core"},
      {:scry_time_series, path: "../scry_time_series"},

      # === BACKEND ENGINES ===
      # Same reasoning as scry_test_core's own identical trio -- none
      # published to Hex yet either. Scry.Test.TimeSeries.Conn exposes
      # one constructor per engine (in_memory/1, ets/1, sqlite/1),
      # sharing the same seed dataset, mirroring scry_test_core's own
      # shape for a real kind instead of core's degenerate one.
      {:scry_engine_inmemory, path: "../scry_engine_inmemory"},
      {:scry_engine_ets, path: "../scry_engine_ets"},
      {:scry_engine_exqlite, path: "../scry_engine_exqlite"},

      # === CODE QUALITY & STATIC ANALYSIS ===
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.14", only: [:dev, :test], runtime: false},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false},
      # Credo is invoked via `MIX_ENV=test mix credo`
      # Dialyzer is invoked via `MIX_ENV=test mix dialyzer`
      # Sobelow is invoked via `MIX_ENV=test mix sobelow`
      # Coveralls is invoked via `MIX_ENV=test mix coveralls

      # === TESTING ===
      {:stream_data, "~> 1.1", only: [:dev, :test]},

      # === DEVELOPMENT TOOLING ===
      # Mix, and Hex are built-in (no deps needed)
      {:ex_doc, "~> 0.40", only: [:dev], runtime: false},
      # ExDoc is invoked via `MIX_ENV=dev mix docs`

      # `mix scry.bench` -- this whole package is test/integration
      # tooling, never a production build in its own right, so unlike
      # `scry_core`'s own `ichor` (which had to stay out of a real
      # downstream production build), there's no equivalent boundary to
      # protect here; a plain, unscoped dependency is the right shape.
      {:exqlite, "~> 0.30"}
    ]
  end

  # Fast/cheap checks first so a broken commit fails quickly; dialyzer
  # (slowest, especially its first PLT build) runs last.
  defp aliases do
    [
      precommit: [
        "format",
        "compile --warnings-as-errors",
        "credo --strict",
        "sobelow",
        "test",
        "dialyzer"
      ]
    ]
  end

  defp description do
    "Shared test/benchmark fixtures for scry_time_series: one seed dataset, servable through " <>
      "three real Scry.Core.EngineBehaviour backends (in-memory, ETS, SQLite) via " <>
      "Scry.Test.TimeSeries.Conn, plus scry_core's own mix scry.query/scry.iex (configured " <>
      "here) and this package's own mix scry.bench for exercising them."
  end

  defp package do
    [
      licenses: ["Apache-2.0"],
      links: %{"GitHub" => "https://github.com/joetjen/scry_test_time_series"},
      files: ~w(lib .formatter.exs mix.exs README.md CHANGELOG.md LICENSE)
    ]
  end

  defp docs do
    [
      main: "readme",
      source_url: "https://github.com/joetjen/scry_test_time_series",
      source_ref: "v#{@version}",
      extras: extras()
    ]
  end

  defp extras do
    [
      "README.md",
      "CHANGELOG.md",
      "LICENSE"
    ]
  end
end
