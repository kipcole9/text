defmodule Text.Spell do
  # The longest word that is corrected; see "Long words" below.
  @max_word_length 20

  @moduledoc """
  Spell correction.

  Uses Peter Norvig's classic edit-distance approach: enumerate
  every word within edit distance 1 (or 2) of the query, intersect
  with a known-words dictionary, and rank by corpus frequency. The
  dictionary and frequencies come from `Text.WordFreq`, so adding
  a language for spell correction is the same as adding it to
  `Text.WordFreq`.

  This is appropriate for one-shot correction of user input. For
  high-throughput use cases, a SymSpell-style precomputed deletion
  index would be faster; that may arrive in a future release.

  ### Edit operations

  Distance-1 edits cover the four single-character mistakes that
  dominate real typing errors:

  * Deletion (`hellp` → `help`).

  * Transposition (`recieve` → `receive`).

  * Replacement (`speel` → `spell`).

  * Insertion (`spel` → `spell`).

  Distance-2 edits are the same operations applied twice. They
  produce many more candidates and are slower but catch
  double-typo cases.

  ### Long words and invalid input

  The number of edits grows with the square of a word's length, so a
  word longer than #{@max_word_length} graphemes is not corrected:
  `correct/2` returns it unchanged, `candidates/2` returns `[word]`
  when it is known and `[]` otherwise, and `edits1/1` returns `[]`.

  A `word` that is not a valid UTF-8 string is treated as having no
  correction (`""`, `[]` or `false`). Unknown options, and options
  with an invalid value, are ignored and the default applies.

  """

  alias Text.WordFreq

  @lowercase ~c"abcdefghijklmnopqrstuvwxyz"
  @default_max_edit 2

  @doc """
  Returns the most likely correction for a word.

  ### Arguments

  * `word` is a single word as a string. Lookup is case-insensitive
    on the dictionary side; the original casing is preserved when
    no correction is needed.

  ### Options

  * `:language` is the language atom passed through to
    `Text.WordFreq`. Default `:en`.

  * `:max_edit_distance` is `1` or `2`. Default `2`.

  ### Returns

  * The best candidate string. If the input is already a known word,
    it is returned unchanged. If no candidate at any considered
    distance is in the dictionary, or the word is longer than
    #{@max_word_length} graphemes, the original word is returned.
    `""` is returned when `word` is not a valid UTF-8 string.

  ### Examples

      iex> Text.Spell.correct("speling")
      "spelling"

      iex> Text.Spell.correct("the")
      "the"

  """
  @spec correct(String.t(), keyword()) :: String.t()
  def correct(word, options \\ []) do
    if Text.Options.string?(word) do
      options = Text.Options.keyword(options)
      count = WordFreq.counter(options)

      case find_candidates(String.downcase(word), max_edit(options), count) do
        [] -> word
        found -> Enum.max_by(found, count)
      end
    else
      ""
    end
  end

  @doc """
  Returns the ranked list of correction candidates for a word.

  Candidates are returned in descending order of corpus frequency.

  ### Arguments

  * `word` is a single word as a string.

  ### Options

  * `:language` is the language atom passed through to
    `Text.WordFreq`. Default `:en`.

  * `:max_edit_distance` is `1` or `2`. Default `2`.

  * `:limit` caps the number of results, a non-negative integer or
    `:infinity`. Default is no limit.

  ### Returns

  * A list of candidate strings, ordered most-likely first. Empty
    when the input has no known-word candidates at any considered
    distance, or is not a valid UTF-8 string.

  ### Examples

      iex> "speling"
      ...> |> Text.Spell.candidates(limit: 3)
      ...> |> Enum.take(1)
      ["spelling"]

      iex> Text.Spell.candidates("xqzwt")
      []

  """
  @spec candidates(String.t(), keyword()) :: [String.t()]
  def candidates(word, options \\ []) do
    if Text.Options.string?(word) do
      options = Text.Options.keyword(options)
      count = WordFreq.counter(options)
      limit = Text.Options.get(options, :limit, :infinity, &limit?/1)

      word
      |> String.downcase()
      |> find_candidates(max_edit(options), count)
      |> Enum.sort_by(count, :desc)
      |> maybe_take(limit)
    else
      []
    end
  end

  @doc """
  Returns true if the word is in the bundled dictionary.

  ### Arguments

  * `word` is a single word as a string.

  ### Options

  * `:language` is the language atom passed through to
    `Text.WordFreq`. Default `:en`.

  ### Returns

  * `true` if the word is known, `false` otherwise, including when
    `word` is not a valid UTF-8 string.

  ### Examples

      iex> Text.Spell.known?("hello")
      true

      iex> Text.Spell.known?("xqzwt")
      false

  """
  @spec known?(String.t(), keyword()) :: boolean()
  def known?(word, options \\ []) do
    WordFreq.count(word, options) > 0
  end

  @doc """
  Returns the set of all distance-1 edits of a word.

  Useful for inspection or building custom correction logic.

  ### Arguments

  * `word` is a string.

  ### Returns

  * A list of unique strings, each one edit operation away from
    the input. `[]` when `word` is longer than #{@max_word_length}
    graphemes or is not a valid UTF-8 string.

  ### Example

      iex> "spel"
      ...> |> Text.Spell.edits1()
      ...> |> Enum.member?("spell")
      true

  """
  @spec edits1(String.t()) :: [String.t()]
  def edits1(word) do
    if Text.Options.string?(word) and String.length(word) <= @max_word_length do
      word_edits(word)
    else
      []
    end
  end

  defp word_edits(word) do
    splits =
      for i <- 0..String.length(word) do
        {String.slice(word, 0, i), String.slice(word, i..-1//1)}
      end

    deletes =
      for {l, r} <- splits, r != "" do
        l <> String.slice(r, 1..-1//1)
      end

    transposes =
      for {l, r} <- splits, String.length(r) > 1 do
        <<a::utf8, b::utf8, rest::binary>> = r
        l <> <<b::utf8, a::utf8>> <> rest
      end

    replaces =
      for {l, r} <- splits, r != "", c <- @lowercase do
        l <> <<c::utf8>> <> String.slice(r, 1..-1//1)
      end

    inserts =
      for {l, r} <- splits, c <- @lowercase do
        l <> <<c::utf8>> <> r
      end

    (deletes ++ transposes ++ replaces ++ inserts)
    |> Enum.uniq()
  end

  defp find_candidates(word, max_edit, count) do
    cond do
      known_in?(word, count) ->
        [word]

      String.length(word) > @max_word_length ->
        []

      true ->
        word
        |> edits1()
        |> known_set(count)
        |> more_edits(word, max_edit, count)
    end
  end

  # Each distance-1 edit's own edits are filtered as they are made, so
  # the full distance-2 list (over a million strings for a 20-letter
  # word) is never built.
  defp more_edits([], word, 2, count) do
    word
    |> edits1()
    |> Enum.flat_map(&known_set(word_edits(&1), count))
    |> Enum.uniq()
  end

  defp more_edits(found, _word, _max_edit, _count) do
    found
  end

  defp max_edit(options) do
    Text.Options.get(options, :max_edit_distance, @default_max_edit, [1, 2])
  end

  defp limit?(limit) do
    limit == :infinity or (is_integer(limit) and limit >= 0)
  end

  defp known_in?(word, count) do
    count.(word) > 0
  end

  defp known_set(words, count) do
    words
    |> Enum.filter(&known_in?(&1, count))
    |> Enum.uniq()
  end

  defp maybe_take(list, :infinity) do
    list
  end

  defp maybe_take(list, n) do
    Enum.take(list, n)
  end
end
