defmodule ExUnitJSON.CompactOutputTest do
  use ExUnit.Case, async: true

  alias ExUnitJSON.CompactOutput

  @summary %{"total" => 1, "passed" => 1}

  describe "build_compact_output/1" do
    test "renders only the summary when the document has no tests (summary_only mode)" do
      assert render(%{"summary" => @summary}) == [%{"summary" => @summary}]
    end

    test "renders one line per test plus summary" do
      tests = [entry(%{"name" => "t1"}), entry(%{"name" => "t2"})]

      assert [%{"n" => "t1"}, %{"n" => "t2"}, %{"summary" => @summary}] =
               render(%{"summary" => @summary, "tests" => tests})
    end

    test "ends with trailing newline" do
      output = IO.iodata_to_binary(CompactOutput.build_compact_output(%{"summary" => @summary}))
      assert String.ends_with?(output, "}\n")
    end

    test "adds module failures to the summary line" do
      module = %{
        "name" => "MyTest",
        "file" => "test/my_test.exs",
        "state" => "failed",
        "failures" => [%{"message" => "setup broke\ndetails"}]
      }

      assert render(%{"summary" => @summary, "tests" => [], "module_failures" => [module]}) == [
               %{
                 "summary" => @summary,
                 "module_failures" => [
                   %{"f" => "test/my_test.exs", "n" => "MyTest", "s" => "failed", "e" => "setup broke"}
                 ]
               }
             ]
    end
  end

  describe "test lines" do
    test "use compact keys" do
      assert render_test(%{"file" => "test/example.exs", "line" => 42, "name" => "test passes"}) ==
               %{"f" => "test/example.exs:42", "n" => "test passes", "s" => "passed"}
    end

    test "include the first error line for failed tests" do
      line = render_test(%{"state" => "failed", "failures" => [%{"message" => "first line\nsecond line"}]})
      assert line["e"] == "first line"
    end

    test "omit the error for passed tests and for failures without details" do
      refute Map.has_key?(render_test(%{}), "e")
      refute Map.has_key?(render_test(%{"state" => "failed"}), "e")
    end

    test "include the filtered flag only when set" do
      assert render_test(%{"state" => "failed", "filtered" => true})["x"] == true
      refute Map.has_key?(render_test(%{"filtered" => false}), "x")
      refute Map.has_key?(render_test(%{}), "x")
    end
  end

  defp entry(attrs) do
    Map.merge(%{"file" => "t.exs", "line" => 1, "name" => "t", "state" => "passed", "failures" => []}, attrs)
  end

  defp render_test(attrs), do: hd(render(%{"summary" => @summary, "tests" => [entry(attrs)]}))

  defp render(doc) do
    doc
    |> CompactOutput.build_compact_output()
    |> IO.iodata_to_binary()
    |> String.split("\n", trim: true)
    |> Enum.map(&JSON.decode!/1)
  end
end
