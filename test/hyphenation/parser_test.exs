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

    test "macros are expanded, including one that uses another" do
      # As in the Esperanto file.
      content = """
      \\def\\adj#1{#1a. #1an.}
      \\edef\\nom#1{\\adj{#1} #1o.}
      \\patterns{
      a1 % after a vowel
      \\nom{1a2d} e2sper
      2jn.
      }
      """

      assert {patterns, %{}} = Parser.parse_tex(content)

      assert patterns == %{
               "a" => [0, 1],
               "ada." => [1, 2, 0, 0, 0],
               "adan." => [1, 2, 0, 0, 0, 0],
               "ado." => [1, 2, 0, 0, 0],
               "esper" => [0, 2, 0, 0, 0, 0],
               "jn." => [2, 0, 0, 0]
             }
    end

    test "unknown commands are dropped, and a macro that uses itself ends" do
      assert {%{"ab" => [0, 1, 0]}, %{}} =
               Parser.parse_tex("\\patterns{\\foo{x1y} a1b}")

      assert {%{"ab" => [0, 1, 0]}, %{}} =
               Parser.parse_tex("\\def\\x#1{\\x{#1}}\\patterns{\\x{c} a1b}")
    end

    test "every block is read, and an unclosed one runs to the end" do
      content = "\\patterns{a1b}\\hyphenation{ta-ble}\\patterns{c1d}\\hyphenation{pro-ject"

      assert Parser.parse_tex(content) ==
               {%{"ab" => [0, 1, 0], "cd" => [0, 1, 0]}, %{"table" => [2], "project" => [3]}}
    end
  end

  describe "includes/1" do
    test "names the files read with input, without their directory" do
      assert Parser.includes("\\input hyph-no.tex\n") == ["hyph-no.tex"]
      assert Parser.includes("\\input hyph-no\n") == ["hyph-no.tex"]
      assert Parser.includes("\\input{../../hyph-no.tex}") == ["hyph-no.tex"]
      assert Parser.includes("% \\input hyph-no.tex\n\\patterns{a1b}") == []
    end
  end

  describe "parse_minima/1" do
    test "the typesetting minima win over those of generation" do
      header = """
      % hyphenmins:
      %     generation:
      %         left: 1
      %         right: 1
      %     typesetting:
      %         left: 2 # But 1 is also possible
      %         right: 3
      """

      assert Parser.parse_minima(header) == {2, 3}
    end

    test "falls back to generation, to minima outside a section, then to TeX's own" do
      assert Parser.parse_minima("%     generation:\n%         left: 1\n%         right: 1\n") ==
               {1, 1}

      assert Parser.parse_minima("% left: 3\n% right: 4\n") == {3, 4}
      assert Parser.parse_minima("\\patterns{a1b}") == {2, 2}
    end
  end
end
