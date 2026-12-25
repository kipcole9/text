defmodule Text.WrapTest do
  use ExUnit.Case, async: true
  doctest Text.Wrap

  alias Text.Wrap

  @prose "Line breaking, also known as word wrapping, is the process of breaking a section " <>
           "of text into lines so that it will fit into the available width of a page, window " <>
           "or other display area. A well-known example is e-mail (72 columns), or so."

  describe "lines/2" do
    test "fills each line with as many words as fit" do
      assert Wrap.lines("aaa bb cc ddddd", width: 6) == ["aaa bb", "cc", "ddddd"]
    end

    test "fits a word that ends exactly at the width" do
      assert Wrap.lines("aaa bbb ccc", width: 7) == ["aaa bbb", "ccc"]
      assert Wrap.lines("aaa bbb ccc", width: 6) == ["aaa", "bbb", "ccc"]
    end

    test "wraps at 80 by default" do
      lines = Wrap.lines(@prose)
      assert Enum.all?(lines, &(String.length(&1) <= 80))
      assert Enum.any?(lines, &(String.length(&1) > 70))
    end

    test "keeps lines within the width and loses only the spaces at breaks" do
      for width <- 13..100 do
        lines = Wrap.lines(@prose, width: width)
        assert Enum.all?(lines, &(String.length(&1) <= width))
        assert Enum.all?(lines, &(&1 == String.trim(&1)))
        assert without_spaces(Enum.join(lines)) == without_spaces(@prose)
      end
    end

    test "never leaves room for the first word of the next line" do
      for width <- 13..100 do
        pairs =
          @prose
          |> Wrap.lines(width: width)
          |> Enum.chunk_every(2, 1, :discard)

        for [line, next] <- pairs do
          [word | _rest] = Unicode.String.split(next, break: :line)
          assert String.length(line) + 1 + String.length(String.trim(word)) > width
        end
      end
    end

    test "breaks after a hyphen and not at a non-breaking space" do
      assert Wrap.lines("a well-known fact", width: 7) == ["a well-", "known", "fact"]
      assert Wrap.lines("at 10\u00A0km", width: 5) == ["at", "10\u00A0km"]
    end

    test "breaks after a zero width space, which is dropped there" do
      assert Wrap.lines("aaa\u200Bbbb", width: 5) == ["aaa", "bbb"]
      assert Wrap.lines("aaa\u200Bbbb", width: 10) == ["aaa\u200Bbbb"]
    end

    test "returns no lines for an empty string" do
      assert Wrap.lines("") == []
    end
  end

  describe "lines/2 with spaces" do
    test "keeps the spaces between words on a line and drops those at its end" do
      assert Wrap.lines("a   b   c   ", width: 5) == ["a   b", "c"]
    end

    test "keeps the spaces at the start of a paragraph" do
      assert Wrap.lines("   aa bb", width: 5) == ["   aa", "bb"]
      assert Wrap.lines("   aaaa", width: 5) == ["   aaaa"]
    end

    test "gives an empty line for a paragraph of spaces" do
      assert Wrap.lines("a\n   \nb") == ["a", "", "b"]
      assert Wrap.lines("   ") == [""]
    end

    test "replaces a tab by a space" do
      assert Wrap.lines("a\tb", indent: "\t") == [" a b"]
    end
  end

  describe "lines/2 with Chinese, Japanese and Thai" do
    test "breaks between characters but not before closing punctuation" do
      assert Wrap.lines("日本語の文章、です。", width: 4) == ["日本語の", "文章、で", "す。"]
      assert Wrap.lines("日本語。", width: 3) == ["日本", "語。"]
    end

    test "keeps all of a run of Thai" do
      text = "ภาษาไทยเป็นภาษาที่สวยงาม"
      assert Enum.join(Wrap.lines(text, width: 8, language: :th)) == text
    end
  end

  describe "lines/2 with :newlines" do
    test "keeps each newline by default" do
      assert Wrap.lines("aa bb\ncc\n\ndd", width: 4) == ["aa", "bb", "cc", "", "dd"]
    end

    test "gives an empty last line for a newline at the end" do
      assert Wrap.lines("a\n") == ["a", ""]
      assert Wrap.lines("a\n", newlines: :reflow) == ["a", ""]
    end

    test "breaks at every mandatory break" do
      for newline <- ["\n", "\r\n", "\r", "\v", "\f", "\u0085", "\u2028", "\u2029"] do
        assert Wrap.lines("a" <> newline <> "b") == ["a", "b"]
      end
    end

    test ":reflow joins the lines of a paragraph" do
      assert Wrap.lines("aa  \n  bb\ncc", newlines: :reflow) == ["aa bb cc"]
      assert Wrap.lines("  aa\n  bb", newlines: :reflow) == ["  aa bb"]
    end

    test ":reflow keeps blank lines" do
      assert Wrap.lines("\na\nb\n\n \nc", newlines: :reflow) == ["", "a b", "", "", "c"]
    end

    test ":reflow separates a hyphen at the end of a line from the next line" do
      assert Wrap.lines("well-\nknown", newlines: :reflow) == ["well- known"]
    end

    test ":reflow adds no space between Chinese or Japanese characters" do
      assert Wrap.lines("日本\n語、\nです", newlines: :reflow) == ["日本語、です"]
      assert Wrap.lines("日本\nabc\n語", newlines: :reflow) == ["日本 abc 語"]
      assert Wrap.lines("한국\n어", newlines: :reflow) == ["한국 어"]
    end
  end

  describe "lines/2 with :overflow" do
    test "keeps a wide word whole by default" do
      assert Wrap.lines("a bbbbbb c", width: 3) == ["a", "bbbbbb", "c"]
    end

    test ":break breaks a wide word between characters" do
      assert Wrap.lines("a bbbbbbb c", width: 3, overflow: :break) == ["a", "bbb", "bbb", "b c"]
    end

    test ":break does not break inside a character" do
      text = String.duplicate("e\u0301", 4)
      assert Wrap.lines(text, width: 3, overflow: :break) == ["e\u0301e\u0301e\u0301", "e\u0301"]
    end

    test ":break puts one character on a line that has no room" do
      assert Wrap.lines("abc", width: 2, indent: "   ", overflow: :break) == ["   a", "bc"]

      assert Wrap.lines("abc", width: 2, hanging_indent: "   ", overflow: :break) == [
               "ab",
               "   c"
             ]
    end
  end

  describe "lines/2 with indents" do
    test "counts the indents in the width" do
      options = [width: 6, indent: "* ", hanging_indent: "  "]
      assert Wrap.lines("aa bb cc", options) == ["* aa", "  bb", "  cc"]
      assert Wrap.lines("aa b cc", options) == ["* aa b", "  cc"]
    end

    test "indents each paragraph but not blank lines" do
      assert Wrap.lines("a\n\nb", indent: "> ") == ["> a", "", "> b"]
    end
  end

  describe "lines/2 with :measure" do
    test "measures with the function" do
      half = fn string -> String.length(string) * 0.5 end
      assert Wrap.lines("aa bb iii", width: 2.5, measure: half) == ["aa bb", "iii"]
    end

    test "takes the default measure for a result that is not a width" do
      for result <- [nil, :wide, "3", -1] do
        assert Wrap.lines("aa bb", width: 3, measure: fn _string -> result end) == ["aa", "bb"]
      end
    end
  end

  describe "wrap/2" do
    test "joins the lines with newlines" do
      assert Wrap.wrap("aa bb\r\ncc\n", width: 3) == "aa\nbb\ncc\n"
      assert Wrap.wrap("") == ""
    end

    test "changes nothing when wrapping its own result" do
      for width <- 13..100 do
        wrapped = Wrap.wrap(@prose, width: width)
        assert Wrap.wrap(wrapped, width: width) == wrapped
      end
    end
  end

  describe "invalid input" do
    test "gives no lines for text that is not a valid string" do
      for text <- [nil, 1, :a, [], %{}, <<255>>, "a" <> <<0xC3>>] do
        assert Wrap.lines(text) == []
        assert Wrap.wrap(text) == ""
      end
    end

    test "ignores options that are unknown or invalid" do
      for options <- [
            nil,
            1,
            [1],
            [:a | :b],
            [unknown: 1],
            [width: 0],
            [width: -1],
            [width: nil],
            [width: "3"],
            [language: 1],
            [language: "zz"],
            [language: ""],
            [newlines: :other],
            [overflow: true],
            [indent: 1],
            [indent: "a\nb"],
            [hanging_indent: <<255>>],
            [measure: 1],
            [measure: &Kernel.+/2]
          ] do
        assert Wrap.lines("ab cd", options) == ["ab cd"]
      end
    end
  end

  defp without_spaces(string) do
    String.replace(string, " ", "")
  end
end
