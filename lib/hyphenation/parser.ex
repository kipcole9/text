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

  # The minima of a file whose header has none, as in TeX.
  @default_minima {2, 2}

  # Macros in a pattern file use other macros one level deep; the limit
  # stops a macro that uses itself.
  @max_macro_depth 4

  @doc "Parses a TeX hyphenation pattern file into `{patterns, exceptions}`."
  def parse_tex(content) when is_binary(content) do
    cleaned = strip_comments(content)
    macros = macros(cleaned)

    patterns =
      cleaned
      |> blocks("patterns")
      |> expand(macros, @max_macro_depth)
      |> tokens()
      |> Enum.map(&parse_pattern/1)
      |> merge_equivalent()

    exceptions =
      cleaned
      |> blocks("hyphenation")
      |> expand(macros, @max_macro_depth)
      |> tokens()
      |> Map.new(&parse_exception/1)

    {patterns, exceptions}
  end

  # The names of the files a pattern file reads with `\input`, as
  # Norwegian Bokmål and Nynorsk share the patterns of `hyph-no.tex`. Only
  # the last part of a path is kept: the file is looked for beside the one
  # that names it.
  @doc false
  def includes(content) do
    cleaned = strip_comments(content)

    for [name] <- Regex.scan(~r/\\input\s*\{?([^\s{}]+)/, cleaned, capture: :all_but_first) do
      name
      |> Path.basename()
      |> with_extension()
    end
  end

  defp with_extension(name) do
    if Path.extname(name) == "" do
      name <> ".tex"
    else
      name
    end
  end

  # The left and right minima in a file's header comment. A file may give
  # those its patterns were generated with as well as those to typeset
  # with, and the latter apply.
  @doc false
  def parse_minima(content) do
    section_minima(content, "typesetting") || section_minima(content, "generation") ||
      bare_minima(content) || @default_minima
  end

  defp section_minima(content, section) do
    minima(content, "#{section}:[^\n]*\n%\\s*left:\\s*(\\d+)[^\n]*\n%\\s*right:\\s*(\\d+)")
  end

  defp bare_minima(content) do
    minima(content, "left:\\s*(\\d+)[^\n]*\n%\\s*right:\\s*(\\d+)")
  end

  defp minima(content, expression) do
    regex = Regex.compile!("^%\\s*" <> expression, "m")

    case Regex.run(regex, content, capture: :all_but_first) do
      [left, right] -> {String.to_integer(left), String.to_integer(right)}
      nil -> nil
    end
  end

  defp strip_comments(content) do
    content
    |> String.split("\n")
    |> Enum.map_join("\n", &String.replace(&1, ~r/%.*$/, ""))
  end

  # The contents of every `\name{...}` in the file, as one string.
  defp blocks(content, name) do
    [_before | openings] = String.split(content, "\\#{name}{")
    Enum.map_join(openings, "\n", &up_to_closing_brace/1)
  end

  # Everything before the brace that closes one already open, or the whole
  # string if none does.
  defp up_to_closing_brace(string) do
    braces = :binary.matches(string, ["{", "}"])

    closing =
      Enum.reduce_while(braces, 1, fn {position, 1}, depth ->
        case {:binary.at(string, position), depth} do
          {?}, 1} -> {:halt, {:closed, position}}
          {?}, _depth} -> {:cont, depth - 1}
          {?{, _depth} -> {:cont, depth + 1}
        end
      end)

    case closing do
      {:closed, position} -> binary_part(string, 0, position)
      _depth -> string
    end
  end

  # Definitions of one parameter, `\def\name#1{body}`, the only form that
  # pattern files use (Esperanto, for its grammatical endings).
  defp macros(content) do
    ~r/\\e?def\s*\\([A-Za-z]+)#1\{/
    |> Regex.split(content, include_captures: true)
    |> definitions()
  end

  defp definitions([_before | rest]) do
    rest
    |> Enum.chunk_every(2)
    |> Map.new(fn [definition, following] ->
      [name] = Regex.run(~r/([A-Za-z]+)#1/, definition, capture: :all_but_first)
      {name, up_to_closing_brace(following)}
    end)
  end

  # Replaces each `\name{argument}` by the macro's body. A command that is
  # not defined in the file stays, and is dropped with its token.
  defp expand(block, macros, depth) when macros == %{} or depth == 0 do
    block
  end

  defp expand(block, macros, depth) do
    ~r/\\([A-Za-z]+)\s*\{([^{}]*)\}/
    |> Regex.replace(block, fn use, name, argument ->
      macros
      |> Map.get(name, use)
      |> String.replace("#1", argument)
    end)
    |> expand(macros, depth - 1)
  end

  defp tokens(block) do
    block
    |> String.split(~r/\s+/, trim: true)
    |> Enum.reject(&String.contains?(&1, ["\\", "{", "}", "#"]))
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
