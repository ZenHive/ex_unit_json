defmodule SampleTest do
  use ExUnit.Case

  import ExUnit.CaptureLog

  require Logger

  test "passes" do
    assert 1 + 1 == 2
  end

  test "also passes" do
    assert true
  end

  test "capture_log sees exactly what the configured level lets through" do
    log = capture_log(fn -> Logger.info("captured info") end)
    assert log =~ "captured info" == (System.get_env("LOGGER_APP_LEVEL") != "warning")
  end

  test "errors are logged and can be captured" do
    Logger.error("uncaptured error")
    assert capture_log(fn -> Logger.error("captured error") end) =~ "captured error"
  end
end
