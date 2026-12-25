defmodule Text.Wrap do
  @moduledoc """
  Wraps plain text to a width.

  `wrap/2` returns the wrapped text and `lines/2` its lines. A line is
  broken only where the
  [Unicode line breaking algorithm](https://www.unicode.org/reports/tr14/)
  allows it: after a space or a hyphen in English, between most
  characters in Chinese and Japanese, and never at a non-breaking space.

  Each line takes as many words as fit. A word wider than the line stays
  whole on a line of its own unless `overflow: :break` is given.

  ### Newlines

  Each newline in the text is kept by default, and the text between two
  newlines is wrapped as a paragraph of its own. With `newlines: :reflow`
  the lines of a paragraph are joined before it is wrapped, and only
  blank lines separate paragraphs. Every mandatory break of the Unicode
  algorithm counts as a newline, such as a carriage return or U+2028, and
  each is a `"\\n"` in the wrapped text.

  ### Spaces

  Spaces at the end of a line are dropped, spaces at the start of a
  paragraph are kept, and a tab is replaced by one space, since its width
  depends on where it falls.

  ### Languages without spaces

  Thai, Lao, Khmer and Burmese are broken between words with the
  dictionaries of `unicode_string`, which are downloaded separately with
  `mix unicode.string.download.dictionaries`. Without them a run of text
  in these languages is one word, however long.

  """

  # A piece is the text between two places where a line may break: the
  # text itself, its width, the spaces after it and their width. The
  # spaces are dropped when the line ends at the piece.
  @typep piece :: {String.t(), number(), String.t(), number()}

  @default_width 80

  # The mandatory breaks of UAX #14 (classes BK, CR, LF and NL).
  @newlines ["\r\n", "\n", "\r", "\v", "\f", "\u0085", "\u2028", "\u2029"]

  # The spaces a line may break after: the space itself, those of line
  # break class BA, U+3000 and the zero width space. A tab has already
  # been replaced by a space.
  defguardp is_breaking_space(codepoint)
            when codepoint in [0x20, 0x1680, 0x200B, 0x205F, 0x3000] or
                   codepoint in 0x2000..0x2006 or codepoint in 0x2008..0x200A

  @doc """
  Wraps text to a width.

  ### Arguments

  * `text` is a UTF-8 string.

  * `options` is a keyword list of options.

  ### Options

  The options are those of `lines/2`.

  ### Returns

  * The lines of `lines/2` joined with `"\\n"`, or

  * `""` when `text` is not a valid UTF-8 string.

  ### Examples

      iex> Text.Wrap.wrap("The quick brown fox jumps over the lazy dog.", width: 16)
      "The quick brown\\nfox jumps over\\nthe lazy dog."

      iex> Text.Wrap.wrap("one two three", width: 9, indent: "* ", hanging_indent: "  ")
      "* one two\\n  three"

  """
  @doc since: "1.2.0"
  @spec wrap(String.t(), keyword()) :: String.t()
  def wrap(text, options \\ []) do
    text
    |> lines(options)
    |> Enum.join("\n")
  end

  @doc """
  Wraps text to a width and returns its lines.

  ### Arguments

  * `text` is a UTF-8 string.

  * `options` is a keyword list of options.

  ### Options

  * `:width` is the greatest width of a line, including its indent, in
    the units of `:measure`. It is a positive number. The default is
    `#{@default_width}`.

  * `:language` is the language of the line breaking rules, as an atom, a
    string or a `Localize.LanguageTag`. The default is `:en`.

  * `:newlines` is `:preserve` to keep each newline in the text, or
    `:reflow` to join the lines of a paragraph and keep only blank lines.
    Joined lines are separated by a space, except between two Chinese or
    Japanese characters, so a word broken after its hyphen is not put back
    together. The default is `:preserve`.

  * `:overflow` says what to do with a word wider than the line: `:allow`
    keeps it whole on a line of its own and `:break` breaks it between
    characters. The default is `:allow`.

  * `:indent` is a string put before the first line of each paragraph.
    Blank lines are not indented. The default is `""`.

  * `:hanging_indent` is a string put before the other lines of each
    paragraph. The default is `""`.

  * `:measure` is a function that takes a string and returns its width, a
    non-negative number. Words and the spaces between them are measured
    separately and their widths added. The default counts characters
    (grapheme clusters).

  Unknown options, and options with an invalid value, are ignored and
  the default applies.

  ### Returns

  * A list of lines without newlines, in which a newline at the end of
    the text gives an empty last line, or

  * `[]` when `text` is empty or is not a valid UTF-8 string.

  ### Examples

      iex> Text.Wrap.lines("The quick brown fox jumps over the lazy dog.", width: 16)
      ["The quick brown", "fox jumps over", "the lazy dog."]

      iex> Text.Wrap.lines("one\\ntwo\\n\\nthree", newlines: :reflow)
      ["one two", "", "three"]

      iex> Text.Wrap.lines("incomprehensible", width: 6, overflow: :break)
      ["incomp", "rehens", "ible"]

  """
  @doc since: "1.2.0"
  @spec lines(String.t(), keyword()) :: [String.t()]
  def lines(text, options \\ [])

  def lines("", _options) do
    []
  end

  def lines(text, options) do
    if Text.Options.string?(text) do
      settings = settings(Text.Options.keyword(options))

      text
      |> String.replace("\t", " ")
      |> String.split(@newlines)
      |> paragraphs(settings.newlines)
      |> Enum.flat_map(&wrap_paragraph(&1, settings))
    else
      []
    end
  end

  # ---- options ----------------------------------------------------------

  defp settings(options) do
    measure = Text.Options.get(options, :measure, &default_measure/1, &is_function(&1, 1))
    width = Text.Options.get(options, :width, @default_width, &positive_number?/1)
    indent = indent(options, :indent)
    hanging_indent = indent(options, :hanging_indent)

    %{
      measure: measure,
      locale: Text.Language.to_locale_string(Text.Options.language(options)),
      newlines: Text.Options.get(options, :newlines, :preserve, [:preserve, :reflow]),
      overflow: Text.Options.get(options, :overflow, :allow, [:allow, :break]),
      indent: indent,
      hanging_indent: hanging_indent,
      first_width: width - measure(indent, measure),
      other_width: width - measure(hanging_indent, measure)
    }
  end

  defp indent(options, key) do
    options
    |> Text.Options.get(key, "", &indent?/1)
    |> String.replace("\t", " ")
  end

  defp indent?(value) do
    Text.Options.string?(value) and not String.contains?(value, @newlines)
  end

  defp positive_number?(value) do
    is_number(value) and value > 0
  end

  # A caller's function that returns something other than a width is
  # answered as the default measure would.
  defp measure(string, measure) do
    width = measure.(string)

    if is_number(width) and width >= 0 do
      width
    else
      default_measure(string)
    end
  end

  # Stands in for the display width function requested of
  # `unicode_string`: it counts a wide character as 1 column, not 2.
  defp default_measure(string) do
    string
    |> graphemes()
    |> length()
  end

  # Not `String.graphemes/1`, which joins the consonants of a Tamil pair
  # that a line break may separate.
  defp graphemes(string) do
    Unicode.String.split(string, break: :grapheme)
  end

  # ---- paragraphs -------------------------------------------------------

  defp paragraphs(lines, :preserve) do
    lines
  end

  defp paragraphs(lines, :reflow) do
    lines
    |> Enum.chunk_by(&blank?/1)
    |> Enum.flat_map(&join_lines/1)
  end

  defp join_lines([first | rest] = lines) do
    if blank?(first) do
      lines
    else
      [join_lines(rest, first, [])]
    end
  end

  defp join_lines([], previous, joined) do
    [previous | joined]
    |> Enum.reverse()
    |> IO.iodata_to_binary()
  end

  defp join_lines([next | rest], previous, joined) do
    {previous, _spaces} = split_trailing_spaces(previous)
    next = trim_leading_spaces(next)

    if ends_ideographic?(previous) and starts_ideographic?(next) do
      join_lines(rest, next, [previous | joined])
    else
      join_lines(rest, next, [" ", previous | joined])
    end
  end

  # Chinese and Japanese are written without spaces between words, so a
  # newline between two of their characters is not a space. The ranges
  # are their punctuation, which has no script of its own.
  defp ends_ideographic?(string) do
    String.match?(String.last(string), ideographic())
  end

  defp starts_ideographic?(string) do
    String.match?(String.first(string), ideographic())
  end

  defp ideographic do
    ~r/^[\p{Han}\p{Hiragana}\p{Katakana}\p{Bopomofo}\x{3001}-\x{303F}\x{30FB}\x{30FC}\x{FF01}-\x{FF65}]/u
  end

  defp blank?(line) do
    trim_leading_spaces(line) == ""
  end

  defp trim_leading_spaces(<<codepoint::utf8, rest::binary>>) when is_breaking_space(codepoint) do
    trim_leading_spaces(rest)
  end

  defp trim_leading_spaces(string) do
    string
  end

  # The string without the breaking spaces at its end, and those spaces.
  # A single walk, since a regular expression anchored at the end takes
  # quadratic time over a long run of spaces inside the string.
  defp split_trailing_spaces(string) do
    size = text_size(string, 0, 0)
    <<text::binary-size(^size), spaces::binary>> = string
    {text, spaces}
  end

  defp text_size(<<codepoint::utf8, rest::binary>>, position, size)
       when is_breaking_space(codepoint) do
    text_size(rest, position + byte_size(<<codepoint::utf8>>), size)
  end

  defp text_size(<<codepoint::utf8, rest::binary>>, position, _size) do
    position = position + byte_size(<<codepoint::utf8>>)
    text_size(rest, position, position)
  end

  defp text_size(<<>>, _position, size) do
    size
  end

  # ---- wrapping ---------------------------------------------------------

  defp wrap_paragraph(paragraph, settings) do
    case pieces(paragraph, settings) do
      [] ->
        [""]

      [first | rest] ->
        rest
        |> fill([first], piece_width(first), settings.first_width, settings.other_width)
        |> render(settings)
    end
  end

  @spec pieces(String.t(), map()) :: [piece()]
  defp pieces(paragraph, settings) do
    paragraph
    |> Unicode.String.split(break: :line, locale: settings.locale)
    |> Enum.map(&split_trailing_spaces/1)
    |> attach_spaces("", [])
    |> Enum.map(&measure_piece(&1, settings.measure))
    |> break_wide_pieces(settings)
  end

  # Every piece has text of its own: spaces on their own belong to the
  # piece before them or, at the start of a paragraph, are the start of
  # the first piece, where they are kept.
  defp attach_spaces([{"", spaces} | rest], leading, []) do
    attach_spaces(rest, leading <> spaces, [])
  end

  defp attach_spaces([{"", spaces} | rest], leading, [{text, previous} | pieces]) do
    attach_spaces(rest, leading, [{text, previous <> spaces} | pieces])
  end

  defp attach_spaces([{text, spaces} | rest], leading, pieces) do
    attach_spaces(rest, "", [{leading <> text, spaces} | pieces])
  end

  defp attach_spaces([], _leading, pieces) do
    Enum.reverse(pieces)
  end

  defp measure_piece({text, ""}, measure) do
    {text, measure(text, measure), "", 0}
  end

  defp measure_piece({text, spaces}, measure) do
    {text, measure(text, measure), spaces, measure(spaces, measure)}
  end

  defp piece_width({_text, width, _spaces, _spaces_width}) do
    width
  end

  defp break_wide_pieces(pieces, %{overflow: :allow}) do
    pieces
  end

  # Broken to the narrower of the two line widths, so that each part fits
  # whichever line it falls on.
  defp break_wide_pieces(pieces, %{overflow: :break} = settings) do
    limit = min(settings.first_width, settings.other_width)
    Enum.flat_map(pieces, &break_wide_piece(&1, limit, settings.measure))
  end

  defp break_wide_piece({_text, width, _spaces, _spaces_width} = piece, limit, _measure)
       when width <= limit do
    [piece]
  end

  defp break_wide_piece({text, _width, spaces, spaces_width}, limit, measure) do
    [first | rest] =
      text
      |> graphemes()
      |> Enum.map(&{&1, measure(&1, measure), "", 0})

    rest
    |> fill([first], piece_width(first), limit, limit)
    |> Enum.map(&join_pieces/1)
    |> List.update_at(-1, &put_spaces(&1, spaces, spaces_width))
  end

  defp join_pieces(pieces) do
    text = Enum.map_join(pieces, &elem(&1, 0))
    width = Enum.reduce(pieces, 0, &(piece_width(&1) + &2))
    {text, width, "", 0}
  end

  defp put_spaces({text, width, _spaces, _spaces_width}, spaces, spaces_width) do
    {text, width, spaces, spaces_width}
  end

  # Puts as many pieces on each line as fit. `line` holds the pieces of
  # the current line, last first, and `used` their width without the
  # spaces after the last. The first line has a width of its own.
  @spec fill([piece()], [piece(), ...], number(), number(), number()) :: [[piece(), ...]]
  defp fill(
         [piece | rest],
         [{_text, _width, _spaces, spaces_width} | _] = line,
         used,
         limit,
         other
       ) do
    width = used + spaces_width + piece_width(piece)

    if width <= limit do
      fill(rest, [piece | line], width, limit, other)
    else
      [Enum.reverse(line) | fill(rest, [piece], piece_width(piece), other, other)]
    end
  end

  defp fill([], line, _used, _limit, _other) do
    [Enum.reverse(line)]
  end

  defp render([first | rest], settings) do
    [
      render_line(first, settings.indent)
      | Enum.map(rest, &render_line(&1, settings.hanging_indent))
    ]
  end

  defp render_line(pieces, prefix) do
    IO.iodata_to_binary([prefix | line_text(pieces)])
  end

  defp line_text([{text, _width, _spaces, _spaces_width}]) do
    [text]
  end

  defp line_text([{text, _width, spaces, _spaces_width} | rest]) do
    [text, spaces | line_text(rest)]
  end
end
