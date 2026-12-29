defmodule ExUnitJSON.ConfigTest do
  use ExUnit.Case, async: false

  alias ExUnitJSON.Config

  # Store original config to restore after each test
  setup do
    original = Application.get_env(:ex_unit_json, :opts)
    on_exit(fn -> Application.put_env(:ex_unit_json, :opts, original) end)
    :ok
  end

  describe "get_opts/0" do
    test "returns empty list when no options configured" do
      Application.delete_env(:ex_unit_json, :opts)
      assert Config.get_opts() == []
    end

    test "returns configured options" do
      Application.put_env(:ex_unit_json, :opts, summary_only: true, failures_only: true)
      opts = Config.get_opts()

      assert Keyword.get(opts, :summary_only) == true
      assert Keyword.get(opts, :failures_only) == true
    end

    test "filters out invalid option keys" do
      Application.put_env(:ex_unit_json, :opts,
        summary_only: true,
        invalid_key: "should be filtered",
        another_bad: 123
      )

      opts = Config.get_opts()

      assert Keyword.get(opts, :summary_only) == true
      refute Keyword.has_key?(opts, :invalid_key)
      refute Keyword.has_key?(opts, :another_bad)
    end

    test "handles non-list config gracefully" do
      Application.put_env(:ex_unit_json, :opts, "not a list")
      assert Config.get_opts() == []
    end

    test "handles nil config" do
      Application.put_env(:ex_unit_json, :opts, nil)
      assert Config.get_opts() == []
    end
  end

  describe "quiet option" do
    test ":quiet is preserved through get_opts/0" do
      Application.put_env(:ex_unit_json, :opts, quiet: true)
      opts = Config.get_opts()
      assert Keyword.get(opts, :quiet) == true
    end

    test ":quiet defaults to nil when not set" do
      Application.put_env(:ex_unit_json, :opts, [])
      opts = Config.get_opts()
      assert Keyword.get(opts, :quiet) == nil
    end
  end

  describe "retry?/0" do
    setup do
      original = Application.get_env(:ex_unit_json, :retry)
      on_exit(fn -> restore_env(:retry, original) end)
      :ok
    end

    test "defaults to true when :retry is not configured" do
      Application.delete_env(:ex_unit_json, :retry)
      assert Config.retry?() == true
    end

    test "returns false when config :ex_unit_json, retry: false" do
      Application.put_env(:ex_unit_json, :retry, false)
      assert Config.retry?() == false
    end

    test "returns true when config :ex_unit_json, retry: true" do
      Application.put_env(:ex_unit_json, :retry, true)
      assert Config.retry?() == true
    end
  end

  describe "retry option" do
    test ":retry is preserved through get_opts/0 (so --no-retry survives validation)" do
      Application.put_env(:ex_unit_json, :opts, retry: false)
      opts = Config.get_opts()
      assert Keyword.get(opts, :retry) == false
    end
  end

  defp restore_env(key, nil), do: Application.delete_env(:ex_unit_json, key)
  defp restore_env(key, value), do: Application.put_env(:ex_unit_json, key, value)
end
