defmodule CoverageApp.Support do
  @moduledoc """
  Lives next to lib/, so it must not count towards the project's coverage.
  """

  def never_called(a), do: a + 1
end
