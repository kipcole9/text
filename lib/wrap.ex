defmodule Text.Wrap do
  @moduledoc """
  Wraps plain text to a width.

  `wrap/2` returns the wrapped text and `lines/2` its lines. A line is
  broken only where the
  [Unicode line breaking algorithm](https://www.unicode.org/reports/tr14/)
  allows it: after a space or a hyphen in English, between most
  characters in Chinese and Japanese, and never at a non-breaking space.

  A word wider than the line stays whole on a line of its own unless
  `overflow: :break` is given.

  ### Choosing the breaks

  The breaks are chosen for the whole paragraph, as TeX does, so that its
  lines are of similar length and its last line is not a single short
  word. A line may then end before it is full, where that makes the lines
  after it better. With `algorithm: :greedy` each line takes as many words
  as fit, as most other tools do.

      iex> text =
      ...>   "Line breaking is the process of breaking a section of text " <>
      ...>     "into lines so that it fits."
      iex> Text.Wrap.lines(text, width: 28, algorithm: :greedy)
      ["Line breaking is the process", "of breaking a section of",
       "text into lines so that it", "fits."]
      iex> Text.Wrap.lines(text, width: 28)
      ["Line breaking is the process", "of breaking a section of",
       "text into lines so that", "it fits."]

  A paragraph with more than 250 words on a line is always wrapped as
  `:greedy` does, since the time to choose the breaks grows with the words
  on a line.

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

  # The best way to break the rest of a paragraph: its cost and the number
  # of pieces on each line.
  @typep solution :: {cost :: number(), line_lengths :: [pos_integer()]}

  @default_width 80

  # Widths are held to this limit, so that squaring one cannot overflow a
  # float, which raises.
  @greatest_width 1.0e100

  # The cost of a line is `@unused_cost` times the square of the part of
  # the width it leaves unused, so an empty line would cost 1000. The other
  # costs are on the same scale. A last line costs nothing for its unused
  # width, but `@short_last_line_cost` if it is one word in less than a
  # quarter of the line. A line that is too wide costs more than any other.
  @unused_cost 1000
  @short_last_line_cost 120
  @too_wide_cost 100_000

  # The most pieces on a line for which the breaks of a whole paragraph are
  # chosen. Text with many characters of no width could otherwise make each
  # search as long as the paragraph.
  @most_pieces_on_line 250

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

  * `:algorithm` is `:optimal` to choose the breaks of a paragraph
    together, or `:greedy` to put as many words as fit on each line. The
    default is `:optimal`.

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

    width =
      options
      |> Text.Options.get(:width, @default_width, &positive_number?/1)
      |> min(@greatest_width)

    indent = indent(options, :indent)
    hanging_indent = indent(options, :hanging_indent)

    %{
      measure: measure,
      width: width,
      algorithm: Text.Options.get(options, :algorithm, :optimal, [:optimal, :greedy]),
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
      min(width, @greatest_width)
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

      [first | rest] = pieces ->
        rest
        |> fill([first], piece_width(first), settings.first_width, settings.other_width)
        |> improve(pieces, settings)
        |> render(settings)
    end
  end

  # A paragraph that fits on one line has nothing to choose. No line of
  # another choice can hold more pieces than two of the filled lines, so
  # these also bound the time the choice takes.
  defp improve([_line] = lines, _pieces, _settings) do
    lines
  end

  defp improve(lines, _pieces, %{algorithm: :greedy}) do
    lines
  end

  defp improve(lines, pieces, settings) do
    if Enum.any?(lines, &(length(&1) > @most_pieces_on_line)) do
      lines
    else
      choose(pieces, settings)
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

  # Finds the breaks of least total cost. Working from the last piece to
  # the first, `ends` holds each piece from the current one on, with the
  # solution for the pieces after it: the places where a line that starts
  # at the current piece could end.
  @spec choose([piece(), ...], map()) :: [[piece(), ...]]
  defp choose([first | rest] = pieces, settings) do
    {solution, ends} =
      rest
      |> Enum.reverse()
      |> Enum.reduce({{0, []}, []}, fn piece, {solution, ends} ->
        ends = [{piece, solution} | ends]
        {best_line(ends, settings.other_width, settings.width), ends}
      end)

    {_cost, line_lengths} =
      best_line([{first, solution} | ends], settings.first_width, settings.width)

    split_lines(pieces, line_lengths)
  end

  defp split_lines([], []) do
    []
  end

  defp split_lines(pieces, [length | line_lengths]) do
    {line, rest} = Enum.split(pieces, length)
    [line | split_lines(rest, line_lengths)]
  end

  # The best solution whose first line starts at the first of `ends`. That
  # piece is on the line even when it is too wide for it.
  @spec best_line([{piece(), solution()}, ...], number(), number()) :: solution()
  defp best_line([{{_text, used, spaces, spaces_width}, {cost, lengths}} | ends], limit, width) do
    best = {cost + line_cost(used, limit, width, lengths, true), [1 | lengths]}
    best_line(ends, used + spaces_width, spaces == "", 1, best, limit, width)
  end

  # `used` is the width of the line so far with its trailing spaces. Of
  # two solutions with the same cost the one with the longer line wins, as
  # it would when filling lines.
  defp best_line([{piece, {cost, lengths}} | ends], used, one_word?, count, best, limit, width) do
    {_text, piece_width, spaces, spaces_width} = piece
    used = used + piece_width

    if used <= limit do
      cost = cost + line_cost(used, limit, width, lengths, one_word?)
      best = cheaper(best, cost, [count + 1 | lengths])
      one_word? = one_word? and spaces == ""
      best_line(ends, used + spaces_width, one_word?, count + 1, best, limit, width)
    else
      best
    end
  end

  defp best_line([], _used, _one_word?, _count, best, _limit, _width) do
    best
  end

  defp cheaper({best_cost, _lengths} = best, cost, _new_lengths) when best_cost < cost do
    best
  end

  defp cheaper(_best, cost, lengths) do
    {cost, lengths}
  end

  # Costs are multiplied by the square of the width rather than divided by
  # it, so that they are exact when the widths are integers. A line with no
  # lines after it is the last.
  defp line_cost(used, limit, width, _lengths_after, _one_word?) when used > limit do
    @too_wide_cost * width * width + @unused_cost * width * (used - limit)
  end

  defp line_cost(used, limit, width, [], true) when used * 4 < limit do
    @short_last_line_cost * width * width
  end

  defp line_cost(_used, _limit, _width, [], _one_word?) do
    0
  end

  defp line_cost(used, limit, _width, _lengths_after, _one_word?) do
    @unused_cost * (limit - used) * (limit - used)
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
