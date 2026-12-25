defmodule Text.Extract.EscapeTest do
  use ExUnit.Case, async: true

  doctest Text.Extract.Escape

  alias Text.Extract.Escape

  describe "minimal/1 with a URL string" do
    test "escapes that are not valid UTF-8 stay escaped" do
      for escaped <- ["%FF", "%CE", "%E2%82", "%C0%AF", "%ED%A0%80", "%F4%90%80%80"] do
        url = "https://example.com/" <> escaped
        assert Escape.minimal(url) == url
      end
    end

    test "valid escapes around invalid ones are still decoded" do
      assert Escape.minimal("https://example.com/%CE%B1%FF%CE%B2") ==
               "https://example.com/α%FFβ"

      assert Escape.minimal("https://example.com/%E2%41") == "https://example.com/%E2A"
    end

    test "raw bytes that are not valid UTF-8 are escaped" do
      assert Escape.minimal(<<"https://example.com/a", 0xFF>>) == "https://example.com/a%FF"
      assert Escape.minimal(<<"https://exa", 0xFF, "mple.com/a">>) == "https://exa%FFmple.com/a"
      assert Escape.minimal(<<0xFF>>) == "%FF"
    end
  end

  describe "minimal/1 with parts" do
    test "a parts list with an invalid entry gives an empty string" do
      invalid = [
        [{:path, nil}],
        [{:path, 1}],
        [{:path, <<0xFF>>}],
        [{:bogus, "a"}],
        [:path],
        [{:path, "a", :extra}],
        [{"path", "a"}],
        [{:path, "a"} | :tail],
        [scheme: "https://", host: "example.com", path: "a", query: nil]
      ]

      for parts <- invalid do
        assert Escape.minimal(parts) == "", "parts #{inspect(parts)}"
      end
    end

    test "a valid parts list is unaffected" do
      assert Escape.minimal(scheme: "https://", host: "example.com", path: "a/b", path: "α") ==
               "https://example.com/a%2Fb/α"
    end
  end

  describe "minimal/1 with other input" do
    test "anything that is not a string or list gives an empty string" do
      for input <- [nil, 1, :url, %{}, {:path, "a"}] do
        assert Escape.minimal(input) == ""
      end
    end
  end
end
