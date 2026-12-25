defmodule Text.Collocation do
  @moduledoc """
  Extract statistically significant word bigrams from a token stream.

  Given a sequence of tokens (or a string that gets tokenised), returns
  the bigrams that occur together more often than chance would predict.
  Useful for surfacing multi-word expressions ("New York", "machine
  learning"), finding domain-specific phrases in a corpus, and as a
  pre-processing step for higher-order analytics.

  ### Association measures

  Three measures are supported:

  * `:frequency` — raw bigram count. Cheapest baseline; biased toward
    high-frequency stop-word pairs.

  * `:pmi` — pointwise mutual information,
    `log(P(a,b) / (P(a) · P(b)))`. Highlights pairs that appear
    together far more than independence predicts. Sensitive to rare
    pairs, so combine with `:min_count`.

  * `:log_likelihood` — Dunning's log-likelihood ratio (G²). Less
    sensitive to rare-pair noise than PMI; the standard choice in
    corpus linguistics.

  ### Defaults

  By default, `bigrams/2` lower-cases tokens, drops bigrams that
  appear fewer than 3 times, and ranks by `:log_likelihood`. Override
  via the keyword options.

  """

  alias Text.Segment

  @measures [:frequency, :pmi, :log_likelihood]

  @typedoc "An association measure used to rank bigrams."
  @type measure :: :frequency | :pmi | :log_likelihood

  @typedoc "A token bigram represented as a 2-element list."
  @type bigram :: [String.t()]

  @doc """
  Returns the most strongly-associated bigrams in `input`.

  ### Arguments

  * `input` is either:

    * a string (tokenised via the `:tokenizer` option), or

    * a pre-tokenised list of strings (treated as a single contiguous
      token stream).

  ### Options

  * `:measure` — `:frequency`, `:pmi`, or `:log_likelihood`. Defaults
    to `:log_likelihood`.

  * `:min_count` — drops bigrams with raw count below this. Defaults
    to `3`. Keeps PMI and friends from being dominated by once-seen
    rare-pair noise.

  * `:k` — number of results. Defaults to `20`. Pass `:infinity` to
    return all bigrams that pass `:min_count`.

  * `:tokenizer` — string-to-tokens function used when `input` is a
    string. Defaults to `&Text.Segment.words/1`.

  * `:fold_case` — when `true` (default), tokens are lowercased.

  * `:stopwords` — a list or `MapSet` of tokens to exclude from
    bigrams. A bigram with either side in the stopword set is dropped.
    Defaults to `[]`.

  ### Returns

  * A list of `{bigram, score}` tuples sorted by score descending,
    where `bigram` is a two-element list. `[]` when `input` is neither
    a valid UTF-8 string nor a list; list elements, and tokens the
    `:tokenizer` returns, that are not valid UTF-8 strings are dropped.

  Unknown options, and options with an invalid value, are ignored and
  the default applies.

  ### Examples

      iex> tokens = ~w[the cat sat on the mat the cat ran fast the cat slept]
      iex> [{top_bigram, _score} | _] =
      ...>   Text.Collocation.bigrams(tokens, min_count: 2, k: 5)
      iex> top_bigram
      ["the", "cat"]

      iex> Text.Collocation.bigrams("a a a", min_count: 1, measure: :frequency)
      [{["a", "a"], 2}]

  """
  # Dialyzer can't always trace the opacity of `MapSet`s constructed at
  # runtime from caller-supplied options through the `Enum.reject/2`
  # boundary; the warning is benign.
  @dialyzer {:nowarn_function, bigrams: 1, bigrams: 2}
  @spec bigrams(String.t() | [String.t()], keyword()) :: [{bigram(), number()}]
  def bigrams(input, options \\ []) do
    options = Text.Options.keyword(options)
    measure = Text.Options.get(options, :measure, :log_likelihood, @measures)
    min_count = Text.Options.get(options, :min_count, 3, &non_negative_integer?/1)
    k = Text.Options.get(options, :k, 20, &count?/1)
    tokenizer = Text.Options.get(options, :tokenizer, &Segment.words/1, &is_function(&1, 1))
    fold_case? = Text.Options.boolean(options, :fold_case, true)
    stopwords = stopword_set(Keyword.get(options, :stopwords, []))

    tokens =
      input
      |> tokenize(tokenizer)
      |> maybe_fold_case(fold_case?)
      |> Enum.reject(&MapSet.member?(stopwords, &1))

    {bigram_counts, unigram_counts, total_bigrams} = count(tokens)

    bigram_counts
    |> Enum.filter(fn {_pair, count} -> count >= min_count end)
    |> Enum.map(fn {pair, count} ->
      score = score_pair(measure, pair, count, unigram_counts, total_bigrams)
      {pair, score}
    end)
    |> Enum.sort_by(fn {_pair, score} -> -score end)
    |> take(k)
  end

  # ---- internal ---------------------------------------------------------

  defp tokenize(tokens, _tokenizer) when is_list(tokens) do
    Text.Options.strings(tokens)
  end

  defp tokenize(input, tokenizer) do
    if Text.Options.string?(input) do
      input
      |> tokenizer.()
      |> Text.Options.strings()
    else
      []
    end
  end

  defp stopword_set(%MapSet{} = stopwords) do
    stopwords
  end

  defp stopword_set(stopwords) do
    stopwords
    |> Text.Options.strings()
    |> MapSet.new()
  end

  defp non_negative_integer?(value) do
    is_integer(value) and value >= 0
  end

  defp count?(value) do
    value == :infinity or non_negative_integer?(value)
  end

  defp maybe_fold_case(tokens, false) do
    tokens
  end

  defp maybe_fold_case(tokens, true) do
    Enum.map(tokens, &String.downcase/1)
  end

  # Walk the token stream once, building unigram and bigram counts.
  defp count(tokens) do
    unigrams = count_terms(tokens)

    bigrams =
      tokens
      |> Enum.chunk_every(2, 1, :discard)
      |> count_terms()

    {bigrams, unigrams, max(length(tokens) - 1, 0)}
  end

  defp count_terms(items) do
    Enum.reduce(items, %{}, fn item, acc ->
      Map.update(acc, item, 1, &(&1 + 1))
    end)
  end

  # ---- measures ---------------------------------------------------------

  defp score_pair(:frequency, _pair, count, _unigrams, _total) do
    count
  end

  defp score_pair(:pmi, [a, b], count, unigrams, total) do
    p_ab = count / total
    p_a = (Map.get(unigrams, a) || 0) / total
    p_b = (Map.get(unigrams, b) || 0) / total

    if p_a == 0 or p_b == 0 do
      0.0
    else
      :math.log(p_ab / (p_a * p_b))
    end
  end

  defp score_pair(:log_likelihood, [a, b], k11, unigrams, total) do
    # 2x2 contingency table:
    #   k11 = count(a, b)            — bigram observed
    #   k12 = count(a, ¬b)           — a followed by non-b
    #   k21 = count(¬a, b)           — non-a followed by b
    #   k22 = count(¬a, ¬b)          — neither
    n_a = Map.get(unigrams, a) || 0
    n_b = Map.get(unigrams, b) || 0

    k12 = max(n_a - k11, 0)
    k21 = max(n_b - k11, 0)
    k22 = max(total - k11 - k12 - k21, 0)

    2 *
      (xlogx(k11) + xlogx(k12) + xlogx(k21) + xlogx(k22) - xlogx(k11 + k12) -
         xlogx(k11 + k21) - xlogx(k12 + k22) - xlogx(k21 + k22) + xlogx(total))
  end

  defp xlogx(0) do
    0.0
  end

  defp xlogx(n) when is_integer(n) and n > 0 do
    n * :math.log(n)
  end

  # ---- top-k ------------------------------------------------------------

  defp take(list, :infinity) do
    list
  end

  defp take(list, k) when is_integer(k) and k >= 0 do
    Enum.take(list, k)
  end
end
