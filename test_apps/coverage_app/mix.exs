defmodule CoverageApp.MixProject do
  use Mix.Project

  def project do
    [
      app: :coverage_app,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      # lib_support/ shares the "lib" prefix but is not part of lib/.
      elixirc_paths: ["lib", "lib_support"],
      test_coverage: [ignore_modules: ignore_modules()],
      deps: deps()
    ]
  end

  defp ignore_modules do
    case System.get_env("COVERAGE_APP_IGNORE", "regex") do
      "regex" -> [~r/^CoverageApp\.Unc/]
      "atom" -> [CoverageApp]
      "none" -> []
    end
  end

  def application do
    [extra_applications: [:logger]]
  end

  def cli do
    [preferred_envs: ["test.json": :test]]
  end

  defp deps do
    [
      {:ex_unit_json, path: "../.."}
    ]
  end
end
