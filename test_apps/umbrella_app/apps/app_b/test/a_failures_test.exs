# Sorts before app_a's test file although app_b runs last.
if System.get_env("UMBRELLA_FAILURES") do
  defmodule AppBFailuresTest do
    use ExUnit.Case

    test "app_b fails" do
      flunk("app_b failure")
    end
  end

  defmodule AppBSetupTest do
    use ExUnit.Case

    setup_all context do
      assert context[:app_b_ready], "app_b setup failure"
      :ok
    end

    test "app_b never runs" do
      assert true
    end
  end
end
