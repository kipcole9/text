defmodule Text.KWIC do
  @moduledoc """
  Keyword-In-Context concordance.

  Given a piece of text and a search term, returns each occurrence of
  the term with a window of surrounding tokens on either side. The
  classic concordancing tool from corpus linguistics, useful for
  inspecting how a word is actually used in a corpus, building
  glossaries, and debugging tokenisation.

  Example display rendering:

      "the quick brown" | "fox" | "jumped over the"
      "the lazy red"    | "fox" | "ran past the"

  Each match is returned as a `Text.KWIC.Match` struct carrying the
  pre-context, the matched token (in its original casing), and the
  post-context. Use `format/2` to turn a match into a readable string
  with the term centred and visually delimited.

  """

  alias Text.Segment

  defmodule Match do
    @moduledoc """
    A single keyword-in-context occurrence.

    ### Fields

    * `position` — zero-based token index within the document where the
      match occurred.

    * `left` — list of tokens preceding the match, in order.

    * `term` — the matched token, in its original casing.

    * `right` — list of tokens following the match, in order.

    """
    @type t :: %__MODULE__{
            position: non_neg_integer(),
            left: [String.t()],
            term: String.t(),
            right: [String.t()]
          }

    defstruct [:position, :left, :term, :right]
  end

  @doc """
  Returns every occurrence of `term` in `text` with surrounding context.

  ### Arguments

  * `text` is a UTF-8 string.

  * `term` is the search term — a single token (e.g. `"cat"`). Multi-word
    phrases are not yet supported.

  ### Options

  * `:context` — number of tokens of context on each side. Defaults to
    `5`.

  * `:case_sensitive` — when `false` (default), the search is
    case-insensitive. The output preserves original casing regardless.

  * `:tokenizer` — a string-to-tokens function. Defaults to
    `&Text.Segment.words/1`.

  ### Returns

  * A list of `Text.KWIC.Match` structs in document order. Returns
    `[]` if the term is not found, or if `text` or `term` is not a
    valid UTF-8 string. Tokens the `:tokenizer` returns that are not
    valid UTF-8 strings are dropped.

  Unknown options, and options with an invalid value, are ignored and
  the default applies.

  ### Examples

      iex> matches = Text.KWIC.concordance("the cat sat on the mat", "cat", context: 2)
      iex> match = hd(matches)
      iex> match.term
      "cat"
      iex> match.left
      ["the"]
      iex> match.right
      ["sat", "on"]
      iex> match.position
      1

      iex> Text.KWIC.concordance("no matches here", "missing")
      []

  """
  @spec concordance(String.t(), String.t(), keyword()) :: [Match.t()]
  def concordance(text, term, options \\ []) do
    if Text.Options.string?(text) and Text.Options.string?(term) do
      find_matches(text, term, Text.Options.keyword(options))
    else
      []
    end
  end

  defp find_matches(text, term, options) do
    context = Text.Options.get(options, :context, 5, &non_negative_integer?/1)
    case_sensitive? = Text.Options.boolean(options, :case_sensitive, false)
    tokenizer = Text.Options.get(options, :tokenizer, &Segment.words/1, &is_function(&1, 1))

    tokens =
      text
      |> tokenizer.()
      |> Text.Options.strings()

    # A tuple, so that each match's context is reached in constant
    # time rather than by walking the list.
    token_tuple = List.to_tuple(tokens)
    needle = fold(term, case_sensitive?)

    tokens
    |> Enum.with_index()
    |> Enum.filter(fn {token, _idx} -> fold(token, case_sensitive?) == needle end)
    |> Enum.map(fn {_token, idx} -> build_match(token_tuple, idx, context) end)
  end

  defp fold(token, true) do
    token
  end

  defp fold(token, false) do
    String.downcase(token)
  end

  defp non_negative_integer?(value) do
    is_integer(value) and value >= 0
  end

  @doc """
  Renders a `Match` as a readable concordance line.

  ### Arguments

  * `match` is a `Text.KWIC.Match`.

  ### Options

  * `:separator` — string placed between the three sections. Defaults
    to `" | "`.

  * `:width` — when set, pads the left context to this many characters
    so multiple lines align in a fixed-width display.

  Unknown options, and options with an invalid value, are ignored and
  the default applies.

  ### Returns

  * A string. `""` when `match` is not a `Text.KWIC.Match`; fields of
    the match that are not strings (or lists of strings) are treated
    as empty.

  ### Examples

      iex> match = %Text.KWIC.Match{
      ...>   position: 1, left: ["the"], term: "cat", right: ["sat", "on"]
      ...> }
      iex> Text.KWIC.format(match)
      "the | cat | sat on"

      iex> match = %Text.KWIC.Match{
      ...>   position: 1, left: ["the"], term: "cat", right: ["sat", "on"]
      ...> }
      iex> Text.KWIC.format(match, separator: " ~ ")
      "the ~ cat ~ sat on"

  """
  @spec format(Match.t(), keyword()) :: String.t()
  def format(match, options \\ [])

  def format(%Match{} = match, options) do
    options = Text.Options.keyword(options)
    separator = Text.Options.get(options, :separator, " | ", &Text.Options.string?/1)
    width = Text.Options.get(options, :width, nil, &width?/1)

    left = Enum.join(Text.Options.strings(match.left), " ")
    right = Enum.join(Text.Options.strings(match.right), " ")
    term = Text.Options.name(match.term) || ""

    left =
      if is_nil(width) do
        left
      else
        String.pad_leading(left, width)
      end

    Enum.join([left, term, right], separator)
  end

  def format(_match, _options) do
    ""
  end

  defp width?(width) do
    is_nil(width) or non_negative_integer?(width)
  end

  # ---- internal ---------------------------------------------------------

  defp build_match(token_tuple, idx, context) do
    left = slice(token_tuple, max(idx - context, 0), idx)
    right = slice(token_tuple, idx + 1, min(idx + 1 + context, tuple_size(token_tuple)))
    term = elem(token_tuple, idx)

    %Match{position: idx, left: left, term: term, right: right}
  end

  # The tokens at `first..(stop - 1)`, as a list. The step is explicit
  # so that an empty slice (`first == stop`) is an empty range rather
  # than a descending one.
  defp slice(token_tuple, first, stop) do
    for index <- first..(stop - 1)//1 do
      elem(token_tuple, index)
    end
  end
end
