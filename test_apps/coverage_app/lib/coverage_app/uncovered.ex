defmodule CoverageApp.Uncovered do
  @moduledoc """
  Never called by the tests, so it lowers the total unless it is ignored.
  """

  # Without debug info :cover cannot instrument the module.
  if System.get_env("COVERAGE_APP_NO_DEBUG_INFO"), do: @compile({:debug_info, false})

  def never_called(a), do: a + 1
end
