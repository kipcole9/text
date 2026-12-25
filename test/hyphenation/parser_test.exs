defmodule Text.Hyphenation.ParserTest do
  use ExUnit.Case, async: true

  alias Text.Hyphenation.Parser

  describe "parse_pattern/1" do
    test "separates letters from priorities" do
      assert Parser.parse_pattern(".ach4") == {".ach", [0, 0, 0, 0, 4]}
      assert Parser.parse_pattern("1a2b") == {"ab", [1, 2, 0]}
    end

    test "a decomposed pattern is composed, and keeps the priorities around the letter" do
      assert Parser.parse_pattern("1e\u03012t3") == {"ét", [1, 2, 3]}
      # A priority inside the letter has no gap to apply to.
      assert Parser.parse_pattern("1e5\u03012t3") == {"ét", [1, 2, 3]}
    end

    test "a letter that is always decomposed keeps its marks apart" do
      # U+0958 has no composed form: it becomes U+0915 U+093C.
      assert Parser.parse_pattern("1\u09582") == {"\u0915\u093C", [1, 0, 2]}
    end
  end

  describe "parse_exception/1" do
    test "counts graphemes and composes the word" do
      assert Parser.parse_exception("as-so-ciate") == {"associate", [2, 4]}
      assert Parser.parse_exception("e\u0301-te\u0301-s") == {"étés", [1, 3]}
    end
  end

  describe "parse_tex/1" do
    test "patterns with the same composed form become one, with the highest priorities" do
      {patterns, exceptions} =
        Parser.parse_tex("\\patterns{\n1é2t % composed\n3e\u0301t4\n}")

      assert patterns == %{"ét" => [3, 2, 4]}
      assert exceptions == %{}
    end
  end
end
