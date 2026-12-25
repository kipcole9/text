defmodule Text.Hyphenation.Parser do
  @moduledoc false

  # Parses a TeX-style hyphenation pattern file (hyph-utf8 / Knuth format)
  # into the lookup structures used by Text.Hyphenation.
  #
  # The output is a `{patterns, exceptions}` tuple:
  #
  #   * `patterns` is a map from the *letters-only* pattern string to a
  #     list of priorities, one entry between each adjacent letter pair
  #     plus one entry at each end. So `.ach4` parses to
  #     `{".ach", [0, 0, 0, 0, 4]}`. The leading "." marks a word-start
  #     anchor; a trailing "." marks word-end.
  #
  #   * `exceptions` is a map from a fully-lowercased exception word (no
  #     hyphens) to the list of hyphenation points, in graphemes.
  #     `as-so-ciate` parses to `{"associate", [2, 4]}`.
  #
  # Both are keyed by the composed (NFC) form, the form in which words are
  # looked up. Some files list a pattern in two canonically equivalent
  # spellings (Greek vowels with tonos and with oxia, Church Slavonic
  # letters composed and decomposed); they become one pattern.

  @doc "Parses a TeX hyphenation pattern file into `{patterns, exceptions}`."
  def parse_tex(content) when is_binary(content) do
    cleaned = strip_comments(content)

    patterns =
      cleaned
      |> extract_block("\\patterns{")
      |> tokens()
      |> Enum.map(&parse_pattern/1)
      |> merge_equivalent()

    exceptions =
      cleaned
      |> extract_block("\\hyphenation{")
      |> tokens()
      |> Map.new(&parse_exception/1)

    {patterns, exceptions}
  end

  defp strip_comments(content) do
    content
    |> String.split("\n")
    |> Enum.map_join("\n", &String.replace(&1, ~r/%.*$/, ""))
  end

  defp extract_block(content, opener) do
    case String.split(content, opener, parts: 2) do
      [_before, after_open] ->
        case String.split(after_open, "}", parts: 2) do
          [block, _rest] -> block
          [block] -> block
        end

      [_only] ->
        ""
    end
  end

  defp tokens(block) do
    block
    |> String.split(~r/\s+/, trim: true)
    |> Enum.reject(&(&1 == ""))
  end

  @doc false
  def parse_pattern(token) do
    {letters, priorities} =
      token
      |> String.to_charlist()
      |> do_split([], [0])

    compose(letters, String.normalize(letters, :nfc), priorities)
  end

  # Moves the priorities of a pattern to the gaps of its composed form. A
  # gap survives if composing the two sides of it separately gives the
  # composed whole; a gap within a composed letter has no counterpart.
  defp compose(letters, letters, priorities) do
    {letters, priorities}
  end

  defp compose(letters, composed, priorities) do
    codepoints = String.to_charlist(letters)

    surviving =
      for {priority, position} <- Enum.with_index(priorities),
          {before_gap, after_gap} = Enum.split(codepoints, position),
          left = :unicode.characters_to_nfc_list(before_gap),
          right = :unicode.characters_to_nfc_list(after_gap),
          List.to_string(left ++ right) == composed,
          into: %{} do
        {length(left), priority}
      end

    composed_length =
      composed
      |> String.to_charlist()
      |> length()

    {composed, Enum.map(0..composed_length, &Map.get(surviving, &1, 0))}
  end

  # Where several patterns have the same composed form, the highest
  # priority wins at each gap, as it does between patterns in a word.
  defp merge_equivalent(patterns) do
    Enum.reduce(patterns, %{}, fn {letters, priorities}, merged ->
      Map.update(merged, letters, priorities, fn existing ->
        Enum.zip_with(existing, priorities, &max/2)
      end)
    end)
  end

  # Walk the chars; build `letters` (reversed) and `priorities` (reversed).
  # Invariant: priorities has one more element than letters.
  defp do_split([], letters, priorities) do
    {letters
     |> Enum.reverse()
     |> List.to_string(), Enum.reverse(priorities)}
  end

  defp do_split([c | rest], letters, [_last | priors_tail]) when c >= ?0 and c <= ?9 do
    do_split(rest, letters, [c - ?0 | priors_tail])
  end

  defp do_split([c | rest], letters, priorities) do
    do_split(rest, [c | letters], [0 | priorities])
  end

  # `String.graphemes/1` depends on the OTP release, and joins consonants
  # that a break may separate in Tamil.
  @doc false
  def graphemes(string) do
    Unicode.String.split(string, break: :grapheme)
  end

  @doc false
  def parse_exception(token) do
    parts = String.split(token, "-")
    word = Enum.join(parts)

    points =
      parts
      |> Enum.drop(-1)
      |> Enum.scan(0, fn part, acc -> acc + length(graphemes(part)) end)

    {String.normalize(word, :nfc), points}
  end
end
