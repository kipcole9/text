defmodule Text.Extract.ScannerTest do
  use ExUnit.Case, async: true

  alias Text.Extract.Scanner

  describe "scan/2" do
    test "ignores invalid options and applies the defaults" do
      text = "see http://example.com and alice@example.com"
      expected = Scanner.scan(text)

      for options <- [nil, "x", :x, [:x], [twitter_quirks: 1]] do
        assert Scanner.scan(text, options) == expected
      end
    end

    test "accepts options as a map" do
      text = "see http://example.com/日本"

      assert Scanner.scan(text, %{twitter_quirks: true}) ==
               Scanner.scan(text, twitter_quirks: true)
    end

    test "text that is not valid UTF-8 is one text fragment" do
      text = <<"see http://example.com ", 0xFF>>
      assert Scanner.scan(text) == [{:text, text}]
    end

    test "text that is not a string has no fragments" do
      for text <- [nil, 1, :text, ~c"http://example.com"] do
        assert Scanner.scan(text) == []
      end
    end
  end
end
