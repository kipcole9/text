defmodule Text.WrapTest do
  use ExUnit.Case, async: true
  doctest Text.Wrap

  alias Text.Wrap

  @prose "Line breaking, also known as word wrapping, is the process of breaking a section " <>
           "of text into lines so that it will fit into the available width of a page, window " <>
           "or other display area. A well-known example is e-mail (72 columns), or so."

  describe "lines/2" do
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
        for algorithm <- [:optimal, :greedy] do
          lines = Wrap.lines(@prose, width: width, algorithm: algorithm)
          assert Enum.all?(lines, &(String.length(&1) <= width))
          assert Enum.all?(lines, &(&1 == String.trim(&1)))
          assert without_spaces(Enum.join(lines)) == without_spaces(@prose)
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

  describe "lines/2 with algorithm: :greedy" do
    test "fills each line with as many words as fit" do
      options = [width: 6, algorithm: :greedy]
      assert Wrap.lines("aaa bb cc ddddd", options) == ["aaa bb", "cc", "ddddd"]
    end

    test "never leaves room for the first word of the next line" do
      for width <- 13..100 do
        pairs =
          @prose
          |> Wrap.lines(width: width, algorithm: :greedy)
          |> Enum.chunk_every(2, 1, :discard)

        for [line, next] <- pairs do
          [word | _rest] = Unicode.String.split(next, break: :line)
          assert String.length(line) + 1 + String.length(String.trim(word)) > width
        end
      end
    end
  end

  describe "lines/2 with algorithm: :optimal" do
    test "is the default" do
      assert Wrap.lines(@prose, width: 21) == Wrap.lines(@prose, width: 21, algorithm: :optimal)
      assert Wrap.lines(@prose, width: 21) != Wrap.lines(@prose, width: 21, algorithm: :greedy)
    end

    test "ends a line early to make the next ones better" do
      assert Wrap.lines("aaa bb cc ddddd", width: 6) == ["aaa", "bb cc", "ddddd"]
    end

    test "leaves no short word alone on the last line" do
      text = "aaaaaa bbbbbb ccc d"
      assert Wrap.lines(text, width: 17, algorithm: :greedy) == ["aaaaaa bbbbbb ccc", "d"]
      assert Wrap.lines(text, width: 17) == ["aaaaaa bbbbbb", "ccc d"]
    end

    test "costs as little as the best of every way to break the text" do
      words = ["a", "bb", "ccc", "dddd", "eeeee", "fffffff", "ggggggggggg"]

      for seed <- 1..300 do
        :rand.seed(:exsss, {seed, 1, 1})
        text = Enum.map_join(1..Enum.random(2..9), " ", fn _index -> Enum.random(words) end)
        width = Enum.random(4..16)
        indent = String.duplicate(" ", Enum.random(0..4))
        hanging_indent = String.duplicate(" ", Enum.random(0..4))
        options = [width: width, indent: indent, hanging_indent: hanging_indent]

        costs =
          for words_on_lines <- groupings(String.split(text)) do
            [first | rest] = Enum.map(words_on_lines, &Enum.join(&1, " "))
            cost([indent <> first | Enum.map(rest, &(hanging_indent <> &1))], width, options)
          end

        assert_in_delta cost(Wrap.lines(text, options), width, options), Enum.min(costs), 1.0e-6
      end
    end

    test "keeps a word that is too wide off the lines it does not need" do
      options = [width: 8, hanging_indent: "    "]
      assert Wrap.lines("aa bbbbb", options) == ["aa bbbbb"]
      assert Wrap.lines("aa bbbbbbbbb c", options) == ["aa", "    bbbbbbbbb", "    c"]
    end

    test "fills lines that hold more than 250 words" do
      text = String.duplicate("a ", 2_000)
      options = [width: 1_000]
      assert Wrap.lines(text, options) == Wrap.lines(text, [algorithm: :greedy] ++ options)
    end

    test "takes linear time for characters of no width" do
      text = String.duplicate("a\u200B", 50_000) <> "bbbb cccc"
      measure = fn string -> String.length(String.replace(string, ["a", "\u200B"], "")) end
      {time, lines} = :timer.tc(fn -> Wrap.lines(text, width: 5, measure: measure) end)
      assert length(lines) == 2
      assert time < 5_000_000
    end
  end

  describe "lines/2 with :hyphenate" do
    test "breaks words at their hyphenation points, adding a hyphen" do
      assert Wrap.lines("hyphenation", width: 8, hyphenate: true) == ["hyphen-", "ation"]
      assert Wrap.lines("hyphenation", width: 8) == ["hyphenation"]
    end

    test "leaves room for the hyphen" do
      options = [hyphenate: true, algorithm: :greedy]
      assert Wrap.lines("a hyphenation", [width: 9] ++ options) == ["a hyphen-", "ation"]
      assert Wrap.lines("a hyphenation", [width: 8] ++ options) == ["a hy-", "phen-", "ation"]
    end

    test "keeps lines within the width and loses only what it adds" do
      for width <- 13..100, algorithm <- [:optimal, :greedy] do
        options = [width: width, algorithm: algorithm, hyphenate: true]
        lines = Wrap.lines(@prose, options)
        assert Enum.all?(lines, &(String.length(&1) <= width))

        assert without_hyphens(Enum.join(lines)) == without_hyphens(@prose)
      end
    end

    test "keeps the punctuation around a word" do
      assert Wrap.lines("(hyphenation),", width: 9, hyphenate: true) == ["(hyphen-", "ation),"]
      assert Wrap.lines("“hyphenation’s”", width: 9, hyphenate: true) == ["“hyphen-", "ation’s”"]
    end

    test "uses the patterns of the language" do
      word = "Donaudampfschifffahrt"
      options = [width: 16, hyphenate: true]
      assert Wrap.lines(word, [language: "de"] ++ options) == ["Donaudampf-", "schifffahrt"]
      assert Wrap.lines(word, [language: :zz] ++ options) == [word]
    end

    test "never separates a letter from its accent" do
      composed = "électricité généralisée"
      decomposed = String.normalize(composed, :nfd)
      options = [width: 8, hyphenate: true, language: :fr]
      lines = Wrap.lines(composed, options)
      assert length(lines) > 2
      assert Enum.map(Wrap.lines(decomposed, options), &String.normalize(&1, :nfc)) == lines
    end

    test "adds nothing inside a URL, an address, a path or an identifier" do
      for text <- [
            "https://example.com/documentation",
            "particular.person@example.com",
            "documentation.configuration",
            "documentation/configuration",
            "configuration_identifier",
            "documentation2"
          ] do
        lines = Wrap.lines("see " <> text, width: 8, hyphenate: true)
        assert Enum.join(lines) in ["see" <> text, "see " <> text]
      end
    end

    test "breaks a syllable that is too wide with overflow: :break" do
      options = [width: 4, hyphenate: true, overflow: :break]
      assert Wrap.lines("strength hyphen", options) == ["stre", "ngth", "hy-", "phen"]
    end

    test "adds no hyphens to lines without room for one" do
      assert Wrap.lines("hyphenation", width: 1, hyphenate: true) == ["hyphenation"]
      assert Wrap.lines("ab", width: 1, hyphenate: true, overflow: :break) == ["a", "b"]
    end
  end

  describe "lines/2 with soft hyphens" do
    test "breaks at a soft hyphen, which becomes a hyphen" do
      assert Wrap.lines("extra\u00ADordinary", width: 10) == ["extra-", "ordinary"]
    end

    test "keeps a soft hyphen that is not at the end of a line and gives it no width" do
      assert Wrap.lines("extra\u00ADordinary", width: 13) == ["extra\u00ADordinary"]
      text = "extra\u00ADordi\u00ADnary"
      assert Wrap.lines(text, width: 10) == ["extra\u00ADordi-", "nary"]
    end

    test "gives no width to soft hyphens whatever the measure says" do
      options = [width: 13, measure: &String.length/1]
      assert Wrap.lines("extra\u00ADordinary", options) == ["extra\u00ADordinary"]
    end

    test "does not hyphenate the word anywhere else" do
      assert Wrap.lines("hyphenat\u00ADion", width: 8, hyphenate: true) == ["hyphenat-", "ion"]
    end

    test "leaves a soft hyphen that ends a word or a paragraph" do
      assert Wrap.lines("ab\u00AD cd\u00AD", width: 2) == ["ab\u00AD", "cd\u00AD"]
    end

    test ":reflow joins a word broken at a soft hyphen" do
      assert Wrap.lines("extra\u00AD\nordinary", newlines: :reflow) == ["extra\u00ADordinary"]
    end

    test "costs as little as the best of every way to break the text" do
      for seed <- 1..300 do
        :rand.seed(:exsss, {seed, 2, 2})

        pieces =
          for _index <- 1..Enum.random(2..9) do
            word = String.duplicate("a", Enum.random(1..6))
            {word, Enum.random([" ", "\u00AD", "\u00AD"])}
          end

        text = pieces |> Enum.map_join(fn {word, separator} -> word <> separator end)
        text = String.replace(text, ~r/[ \x{AD}]$/u, "")
        width = Enum.random(4..16)
        options = [width: width, indent: "", hanging_indent: ""]

        costs =
          for pieces_on_lines <- groupings(pieces) do
            {last, others} = List.pop_at(pieces_on_lines, -1)
            cost(Enum.map(others, &line_of(&1, "-")) ++ [line_of(last, "")], width, options)
          end

        assert_in_delta cost(Wrap.lines(text, options), width, options), Enum.min(costs), 1.0e-6
      end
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
      assert Wrap.lines("日本語の文章、です。", width: 8) == ["日本語の", "文章、で", "す。"]
      assert Wrap.lines("日本語。", width: 6) == ["日本", "語。"]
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
    test "measures terminal columns by default" do
      assert Wrap.lines("日本語", width: 6) == ["日本語"]
      assert Wrap.lines("日本語", width: 5) == ["日本", "語"]
      assert Wrap.lines("cafe\u0301 au", width: 7) == ["cafe\u0301 au"]
      assert Wrap.lines("👨‍👩‍👧 🇦🇺 ab", width: 5) == ["👨‍👩‍👧 🇦🇺", "ab"]
    end

    test "keeps lines within the width in every script" do
      for text <- [
            "日本語の文章、です。",
            "👨‍👩‍👧 family 🇦🇺 flag ｶﾞ",
            "தமிழ் பக்கம் எழுத்து",
            "❤️❤️❤️ ok"
          ],
          width <- 2..20 do
        lines = Wrap.lines(text, width: width, overflow: :break)
        assert Enum.all?(lines, &(Unicode.String.display_width(&1) <= width))
        assert without_spaces(Enum.join(lines)) == without_spaces(text)
      end
    end

    test "takes the ambiguous characters as wide when asked" do
      measure = &Unicode.String.display_width(&1, ambiguous: :wide)
      assert Wrap.lines("±± ±±", width: 5) == ["±± ±±"]
      assert Wrap.lines("±± ±±", width: 5, measure: measure) == ["±±", "±±"]
    end

    test "measures with the function" do
      half = fn string -> String.length(string) * 0.5 end
      assert Wrap.lines("aa bb iii", width: 2.5, measure: half) == ["aa bb", "iii"]
    end

    test "accepts widths of any size" do
      for width <- [1.0e308, 10 ** 400] do
        assert Wrap.lines("a b", measure: fn _string -> width end, width: 1) == ["a", "b"]
        assert Wrap.lines("a b", measure: fn _string -> width end, width: width) == ["a", "b"]
        assert Wrap.lines("a b", width: width) == ["a b"]
      end

      assert Wrap.lines("a b", width: 1.0e-300) == ["a", "b"]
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
            [algorithm: :other],
            [width: 0],
            [width: -1],
            [width: nil],
            [width: "3"],
            [language: 1],
            [language: "zz"],
            [language: ""],
            [newlines: :other],
            [overflow: true],
            [hyphenate: :yes],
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

  # Every way to put the words on lines, in order.
  defp groupings([word]) do
    [[[word]]]
  end

  defp groupings([word | rest]) do
    Enum.flat_map(groupings(rest), fn [first | others] = lines ->
      [[[word] | lines], [[word | first] | others]]
    end)
  end

  # The line that ends at the last piece, with the given hyphen if the
  # line is broken at a soft hyphen.
  defp line_of(pieces, hyphen) do
    {{word, separator}, others} = List.pop_at(pieces, -1)
    start = Enum.map_join(others, fn {word, separator} -> word <> separator end)

    if separator == " " do
      start <> word
    else
      start <> word <> hyphen
    end
  end

  # The cost of the lines, written apart from the library. Only one piece
  # on its own may be wider than the line. No text it is given has a hyphen
  # of its own.
  defp cost(lines, width, options) do
    last = length(lines) - 1
    hyphens = Enum.map(lines, &String.ends_with?(&1, "-"))

    repeated =
      hyphens
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.count(&(&1 == [true, true]))

    hyphen_costs = 20 * Enum.count(hyphens, & &1) + 40 * repeated
    hyphen_costs + Enum.sum(line_costs(lines, last, width, options))
  end

  defp line_costs(lines, last, width, options) do
    lines
    |> Enum.with_index()
    |> Enum.map(fn {line, index} ->
      limit = width - String.length(indent_of(index, options))
      pieces = String.split(line, [" ", "\u00AD"], trim: true)
      text = String.replace(String.trim(line), "\u00AD", "")
      unused = limit - String.length(text)

      cond do
        unused < 0 and length(pieces) > 1 -> 1.0e9
        unused < 0 -> 100_000 - 1000 * unused / width
        index < last -> 1000 * (unused / width) ** 2
        not String.contains?(text, " ") and String.length(text) < limit / 4 -> 120
        true -> 0
      end
    end)
  end

  defp indent_of(0, options) do
    options[:indent]
  end

  defp indent_of(_index, options) do
    options[:hanging_indent]
  end

  defp without_hyphens(string) do
    String.replace(string, [" ", "-"], "")
  end

  defp without_spaces(string) do
    String.replace(string, " ", "")
  end
end
