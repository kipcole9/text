defmodule Text.Similarity do
  @moduledoc """
  Set- and vector-based string similarity coefficients.

  Where `Text.Distance` answers "how many edits separate these strings",
  this module answers "how much do these strings have in common". The
  two views complement each other — edit distance is sensitive to local
  insertions and transpositions, while set-based similarity is robust
  against word reorderings and is what most search-and-deduplication
  pipelines reach for first.

  ### Inputs

  Every function in this module accepts either:

  * **two strings** — they are converted to a bag of grapheme n-grams
    using the `:n` option (default `2`, i.e. character bigrams), or

  * **two pre-computed token bags** — any enumerable of comparable terms
    (typically strings, atoms, or n-gram lists from `Text.Ngram.ngram/2`).

  String inputs that are shorter than `n` graphemes produce empty bags;
  see "Edge cases" below for how empty bags are handled.

  ### Edge cases

  * Two empty bags are vacuously similar (`1.0`).

  * One empty and one non-empty is `0.0`.

  * For very short strings, prefer a smaller `:n` or use
    `Text.Distance` instead — n-gram similarity loses meaning below
    the n-gram length.

  ### Algorithms

  | Function | Formula | Range | Notes |
  |---|---|---|---|
  | `jaccard/3` | `\|A ∩ B\| / \|A ∪ B\|` | `0.0..1.0` | Set-level; ignores duplicates |
  | `dice/3` | `2\|A ∩ B\| / (\|A\| + \|B\|)` | `0.0..1.0` | A.k.a. Sørensen-Dice |
  | `overlap/3` | `\|A ∩ B\| / min(\|A\|, \|B\|)` | `0.0..1.0` | Szymkiewicz-Simpson; favours containment |
  | `cosine/3` | `dot(a, b) / (‖a‖ · ‖b‖)` | `0.0..1.0` | Multi-set / TF; weighted by repetition |
  | `jaro/2` | `1.0 - Text.Distance.jaro/2` | `0.0..1.0` | Same as `String.jaro_distance/2` |
  | `jaro_winkler/3` | `1.0 - Text.Distance.jaro_winkler/3` | `0.0..1.0` | Jaro with prefix bonus |

  ### Invalid input

  Every function returns `0.0` rather than raising when an argument is
  neither a valid UTF-8 string nor a token enumerable (`nil`, a
  number, a tuple, an improper list, a string that is not valid
  UTF-8). Unknown options, and options with an invalid value, are
  ignored and the default applies.

  """

  @default_n 2

  @typedoc """
  A bag of tokens — anything `Enum` can iterate. Strings get converted
  to grapheme n-grams; lists, MapSets, etc. are used as-is.

  """
  @type bag :: String.t() | Enumerable.t()

  @doc """
  Returns the Jaccard similarity coefficient.

  Computed as `|A ∩ B| / |A ∪ B|` over the *sets* (deduplicated bags) of
  tokens. Returns `1.0` for identical sets, `0.0` for disjoint sets,
  and `1.0` for two empty sets.

  ### Arguments

  * `a` is a string or token enumerable.

  * `b` is a string or token enumerable.

  ### Options

  * `:n` — the n-gram size used when `a` or `b` is a string, a
    positive integer. Defaults to `#{@default_n}`. Ignored when both
    inputs are pre-tokenized.

  Unknown options, and options with an invalid value, are ignored and
  the default applies.

  ### Returns

  * A float in `[0.0, 1.0]`. `0.0` is returned when `a` or `b` is
    neither a valid UTF-8 string nor a token enumerable.

  ### Examples

      iex> Text.Similarity.jaccard("night", "nacht")
      0.14285714285714285

      iex> Text.Similarity.jaccard("night", "nacht", n: 1)
      0.42857142857142855

      iex> Text.Similarity.jaccard("night", "night")
      1.0

      iex> Text.Similarity.jaccard("abc", "xyz")
      0.0

      iex> Text.Similarity.jaccard("", "")
      1.0

      iex> Text.Similarity.jaccard(~w[red green blue], ~w[blue yellow])
      0.25

  """
  # The MapSets returned by `to_sets/3` lose dialyzer's opacity tag
  # at the function-call boundary; the warnings on `MapSet.size/1`
  # and `MapSet.intersection/2` are benign.
  @dialyzer {:nowarn_function, jaccard: 2, jaccard: 3, dice: 2, dice: 3, overlap: 2, overlap: 3}
  @spec jaccard(bag(), bag(), keyword()) :: float()
  def jaccard(a, b, options \\ []) do
    case to_sets(a, b, options) do
      {:ok, a_set, b_set} -> jaccard_sets(a_set, b_set)
      :error -> 0.0
    end
  end

  defp jaccard_sets(a_set, b_set) do
    intersect = MapSet.size(MapSet.intersection(a_set, b_set))
    union = MapSet.size(MapSet.union(a_set, b_set))

    if union == 0 do
      1.0
    else
      intersect / union
    end
  end

  @doc """
  Returns the Sørensen-Dice coefficient.

  Computed as `2|A ∩ B| / (|A| + |B|)` over the *sets* (deduplicated
  bags) of tokens. Dice gives a higher score than Jaccard for the same
  inputs and is often preferred for short strings. Returns `1.0` for
  identical sets and `0.0` for disjoint sets.

  ### Arguments

  * `a` is a string or token enumerable.

  * `b` is a string or token enumerable.

  ### Options

  * `:n` — n-gram size when inputs are strings, a positive integer.
    Defaults to `#{@default_n}`.

  Unknown options, and options with an invalid value, are ignored and
  the default applies.

  ### Returns

  * A float in `[0.0, 1.0]`. `0.0` is returned when `a` or `b` is
    neither a valid UTF-8 string nor a token enumerable.

  ### Examples

      iex> Text.Similarity.dice("night", "nacht")
      0.25

      iex> Text.Similarity.dice("night", "night")
      1.0

      iex> Text.Similarity.dice("abc", "xyz")
      0.0

      iex> Text.Similarity.dice("", "")
      1.0

  """
  @spec dice(bag(), bag(), keyword()) :: float()
  def dice(a, b, options \\ []) do
    case to_sets(a, b, options) do
      {:ok, a_set, b_set} -> dice_sets(a_set, b_set)
      :error -> 0.0
    end
  end

  defp dice_sets(a_set, b_set) do
    a_size = MapSet.size(a_set)
    b_size = MapSet.size(b_set)
    intersect = MapSet.size(MapSet.intersection(a_set, b_set))

    if a_size + b_size == 0 do
      1.0
    else
      2 * intersect / (a_size + b_size)
    end
  end

  @doc """
  Returns the overlap coefficient (Szymkiewicz-Simpson similarity).

  Computed as `|A ∩ B| / min(|A|, |B|)`. Unlike Jaccard or Dice, the
  overlap coefficient reaches `1.0` whenever one set is fully contained
  in the other — making it the right choice when the question is
  "is one of these a subset of the other?" rather than "are these the
  same size and content?".

  ### Arguments

  * `a` is a string or token enumerable.

  * `b` is a string or token enumerable.

  ### Options

  * `:n` — n-gram size when inputs are strings, a positive integer.
    Defaults to `#{@default_n}`.

  Unknown options, and options with an invalid value, are ignored and
  the default applies.

  ### Returns

  * A float in `[0.0, 1.0]`. `0.0` is returned when `a` or `b` is
    neither a valid UTF-8 string nor a token enumerable.

  ### Examples

      iex> Text.Similarity.overlap("night", "nights")
      1.0

      iex> Text.Similarity.overlap("night", "nacht")
      0.25

      iex> Text.Similarity.overlap("abc", "xyz")
      0.0

      iex> Text.Similarity.overlap("", "")
      1.0

  """
  @spec overlap(bag(), bag(), keyword()) :: float()
  def overlap(a, b, options \\ []) do
    case to_sets(a, b, options) do
      {:ok, a_set, b_set} -> overlap_sets(a_set, b_set)
      :error -> 0.0
    end
  end

  defp overlap_sets(a_set, b_set) do
    a_size = MapSet.size(a_set)
    b_size = MapSet.size(b_set)
    intersect = MapSet.size(MapSet.intersection(a_set, b_set))
    smaller = min(a_size, b_size)

    cond do
      a_size == 0 and b_size == 0 -> 1.0
      smaller == 0 -> 0.0
      true -> intersect / smaller
    end
  end

  @doc """
  Returns the cosine similarity over term-frequency vectors.

  Unlike `jaccard/3`, `dice/3`, and `overlap/3`, cosine treats each
  input as a *multiset* and weights similarity by how often each token
  appears. For strings of n-grams this is rarely interesting — most
  short strings have unique n-grams — but for word-level inputs (where
  the same word repeats) cosine is the standard choice.

  Computed as `dot(a, b) / (‖a‖ · ‖b‖)`, where the vectors are indexed
  by the union of terms. Returns `1.0` for proportional vectors and
  `0.0` when there are no shared terms.

  ### Arguments

  * `a` is a string or token enumerable.

  * `b` is a string or token enumerable.

  ### Options

  * `:n` — n-gram size when inputs are strings, a positive integer.
    Defaults to `#{@default_n}`.

  Unknown options, and options with an invalid value, are ignored and
  the default applies.

  ### Returns

  * A float in `[0.0, 1.0]`. `0.0` is returned when `a` or `b` is
    neither a valid UTF-8 string nor a token enumerable.

  ### Examples

      iex> Text.Similarity.cosine("night", "night")
      1.0

      iex> Text.Similarity.cosine("abc", "xyz")
      0.0

      iex> Text.Similarity.cosine("", "")
      1.0

      iex> Text.Similarity.cosine(~w[the cat sat on the mat], ~w[the dog sat on the log])
      0.7499999999999999

  """
  @spec cosine(bag(), bag(), keyword()) :: float()
  def cosine(a, b, options \\ []) do
    case to_bags(a, b, options) do
      {:ok, a_bag, b_bag} -> cosine_frequencies(count_terms(a_bag), count_terms(b_bag))
      :error -> 0.0
    end
  end

  defp cosine_frequencies(a_freq, b_freq) do
    case {map_size(a_freq), map_size(b_freq)} do
      {0, 0} ->
        1.0

      {0, _} ->
        0.0

      {_, 0} ->
        0.0

      _ ->
        dot =
          a_freq
          |> Enum.reduce(0, fn {term, count_a}, acc ->
            acc + count_a * Map.get(b_freq, term, 0)
          end)

        norm_a =
          a_freq
          |> Map.values()
          |> sum_squares()
          |> :math.sqrt()

        norm_b =
          b_freq
          |> Map.values()
          |> sum_squares()
          |> :math.sqrt()

        dot / (norm_a * norm_b)
    end
  end

  defp sum_squares(values) do
    Enum.reduce(values, 0, fn v, acc -> acc + v * v end)
  end

  defp count_terms(enumerable) do
    Enum.reduce(enumerable, %{}, fn term, acc ->
      Map.update(acc, term, 1, &(&1 + 1))
    end)
  end

  @doc """
  Returns the Jaro similarity between two strings.

  This is the complement of `Text.Distance.jaro/2` and is also
  available as `String.jaro_distance/2` in the standard library — it
  is provided here so callers can keep the rest of the similarity
  surface in one module.

  ### Arguments

  * `a` is a UTF-8 string.

  * `b` is a UTF-8 string.

  ### Returns

  * A float in `[0.0, 1.0]` where `1.0` means identical and `0.0`
    means completely different. `0.0` is returned when `a` or `b` is
    not a valid UTF-8 string.

  ### Examples

      iex> Text.Similarity.jaro("MARTHA", "MARTHA")
      1.0

      iex> Text.Similarity.jaro("MARTHA", "MARHTA")
      ...> |> Float.round(4)
      0.9444

  """
  @spec jaro(String.t(), String.t()) :: float()
  def jaro(a, b) do
    if Text.Options.string?(a) and Text.Options.string?(b) do
      String.jaro_distance(a, b)
    else
      0.0
    end
  end

  @doc """
  Returns the Jaro-Winkler similarity between two strings.

  Complement of `Text.Distance.jaro_winkler/3`. Accepts the same
  options.

  ### Arguments

  * `a` is a UTF-8 string.

  * `b` is a UTF-8 string.

  ### Options

  * `:prefix_scale` — defaults to `0.1`.

  * `:max_prefix_length` — defaults to `4`.

  See `Text.Distance.jaro_winkler/3` for the valid values.

  ### Returns

  * A float in `[0.0, 1.0]`, or `0.0` when `a` or `b` is not a valid
    UTF-8 string.

  ### Examples

      iex> Text.Similarity.jaro_winkler("MARTHA", "MARHTA")
      ...> |> Float.round(4)
      0.9611

      iex> Text.Similarity.jaro_winkler("MARTHA", "MARTHA")
      1.0

  """
  @spec jaro_winkler(String.t(), String.t(), keyword()) :: float()
  def jaro_winkler(a, b, options \\ []) do
    distance = Text.Distance.jaro_winkler(a, b, options)

    if is_nil(distance) do
      0.0
    else
      1.0 - distance
    end
  end

  # ---- internal helpers --------------------------------------------------

  defp to_sets(a, b, options) do
    case to_bags(a, b, options) do
      {:ok, a_bag, b_bag} -> {:ok, MapSet.new(a_bag), MapSet.new(b_bag)}
      :error -> :error
    end
  end

  # Both arguments as token lists, or `:error` when either is neither a
  # valid string nor an enumerable of tokens.
  defp to_bags(a, b, options) do
    n =
      options
      |> Text.Options.keyword()
      |> Text.Options.get(:n, @default_n, &positive_integer?/1)

    with {:ok, a_bag} <- to_bag(a, n),
         {:ok, b_bag} <- to_bag(b, n) do
      {:ok, a_bag, b_bag}
    end
  end

  defp to_bag(string, n) when is_binary(string) do
    if Text.Options.string?(string) do
      {:ok, string_to_ngrams(string, n)}
    else
      :error
    end
  end

  defp to_bag(list, _n) when is_list(list) do
    if proper_list?(list) do
      {:ok, list}
    else
      :error
    end
  end

  defp to_bag(other, _n) do
    if is_nil(Enumerable.impl_for(other)) do
      :error
    else
      {:ok, Enum.to_list(other)}
    end
  end

  defp proper_list?([]) do
    true
  end

  defp proper_list?([_ | rest]) do
    proper_list?(rest)
  end

  defp proper_list?(_tail) do
    false
  end

  defp positive_integer?(value) do
    is_integer(value) and value > 0
  end

  defp string_to_ngrams(string, n) do
    string
    |> String.graphemes()
    |> Enum.chunk_every(n, 1, :discard)
  end
end
