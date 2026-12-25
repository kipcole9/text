defmodule Text.WordCloud.Tokens do
  @moduledoc false
  # Shared tokenization helpers for `Text.WordCloud` backends. Internal
  # API — not part of the public surface.
  #
  # Centralises the `text → sentences → words → folded → stopword-filtered`
  # pipeline so every backend works against a consistent token stream.
  # YAKE additionally needs sentence boundaries (the "different sentence"
  # feature), and TextRank needs the unfiltered token stream to build a
  # co-occurrence graph that respects stopword positions, so we expose
  # both shapes from the same call.

  alias Text.Segment

  @type sentence_tokens :: [String.t()]

  @type prepared :: %{
          sentences: [sentence_tokens()],
          tokens: [String.t()],
          stopwords: MapSet.t(String.t())
        }

  @doc """
  Tokenises `input` and applies the orchestrator's pre-processing.

  Returns a map with three keys:

  * `:sentences` — list of sentence-grouped token lists, after folding
    and stopword filtering.

  * `:tokens` — flat list of all (folded, filtered) tokens.

  * `:stopwords` — the resolved stopword set, useful to backends that
    treat stopwords as phrase boundaries rather than dropping them
    outright.

  Accepts a binary or a list of binaries. List input is treated as a
  corpus of independent documents; sentences from later documents
  follow those of earlier ones in the output.

  """
  @spec prepare(term(), term()) :: prepared()
  def prepare(input, options) do
    options = options(options, {1, 1})
    case_fold? = Keyword.fetch!(options, :case_fold)
    locale = Keyword.fetch!(options, :locale)
    stopwords = stopword_set(options)

    sentences =
      input
      |> documents()
      |> Enum.flat_map(&split_into_sentences(&1, locale))
      |> Enum.map(&split_words(&1, locale))
      |> Enum.map(&maybe_fold(&1, case_fold?))
      |> Enum.map(&Enum.reject(&1, fn token -> MapSet.member?(stopwords, token) end))
      |> Enum.filter(&match?([_ | _], &1))

    tokens = Enum.concat(sentences)

    %{sentences: sentences, tokens: tokens, stopwords: stopwords}
  end

  @doc """
  Generates n-gram candidates for each sentence within `min..max`.

  Skips n-grams that span across a stopword/punctuation boundary by
  virtue of operating on the already-filtered sentence-grouped tokens.
  Returns a flat list of `{ngram_tokens, kind}` pairs ready for
  candidate counting; `kind` is `:word` for unigrams and `:phrase`
  for n>1.

  """
  @spec candidates([sentence_tokens()], pos_integer(), pos_integer()) ::
          [{[String.t()], :word | :phrase}]
  def candidates(sentences, min_n, max_n)
      when is_integer(min_n) and is_integer(max_n) and min_n >= 1 and max_n >= min_n do
    Enum.flat_map(sentences, fn sentence ->
      Enum.flat_map(min_n..max_n//1, fn n ->
        sentence
        |> Enum.chunk_every(n, 1, :discard)
        |> Enum.map(fn chunk -> {chunk, kind_for(n)} end)
      end)
    end)
  end

  @doc """
  Counts identical n-grams, returning `[{[tokens], count, kind}]`.

  Stable ordering: n-grams are returned in the order of their first
  appearance, with `count` being the total number of occurrences.

  """
  @spec count_candidates([{[String.t()], :word | :phrase}]) ::
          [{[String.t()], pos_integer(), :word | :phrase}]
  def count_candidates(candidates) do
    candidates
    |> Enum.reduce({%{}, []}, fn {tokens, kind}, {counts, order} ->
      case Map.fetch(counts, tokens) do
        {:ok, _} ->
          {Map.update!(counts, tokens, &(&1 + 1)), order}

        :error ->
          {Map.put(counts, tokens, 1), [{tokens, kind} | order]}
      end
    end)
    |> then(fn {counts, order} ->
      order
      |> Enum.reverse()
      |> Enum.map(fn {tokens, kind} -> {tokens, Map.fetch!(counts, tokens), kind} end)
    end)
  end

  @doc """
  The documents in `input`: `[input]` for a valid UTF-8 string, the
  valid strings of a list, and `[]` for anything else.

  """
  @spec documents(term()) :: [String.t()]
  def documents(input) when is_binary(input) do
    if String.valid?(input) do
      [input]
    else
      []
    end
  end

  def documents(input) do
    Text.Options.strings(input)
  end

  @doc """
  Returns `options` as a keyword list with the options every backend
  shares validated: `:ngram_range` (defaulting to `ngram_default`),
  `:case_fold`, `:locale` and `:stopwords`. An invalid value takes the
  default; other options are kept as given.

  """
  @spec options(term(), {pos_integer(), pos_integer()}) :: keyword()
  def options(options, ngram_default) do
    options = Text.Options.keyword(options)

    Keyword.merge(options,
      ngram_range: Text.Options.get(options, :ngram_range, ngram_default, &ngram_range?/1),
      case_fold: Text.Options.boolean(options, :case_fold, true),
      locale: Text.Options.get(options, :locale, nil, &Text.Options.string?/1),
      stopwords: Text.Options.get(options, :stopwords, :auto, &stopwords?/1)
    )
  end

  @doc """
  Whether `range` is a valid `{min, max}` n-gram range.
  """
  @spec ngram_range?(term()) :: boolean()
  def ngram_range?({min, max}) when is_integer(min) and is_integer(max) do
    min >= 1 and max >= min
  end

  def ngram_range?(_range) do
    false
  end

  @doc """
  Resolves the `:stopwords` option to a set of stopwords.
  """
  @spec stopword_set(keyword()) :: MapSet.t(String.t())
  def stopword_set(options) do
    case Keyword.get(options, :stopwords, :auto) do
      :none ->
        MapSet.new()

      {:extend, extras} ->
        extend_stopwords(options, extras)

      %MapSet{} = set ->
        set

      list when is_list(list) ->
        list
        |> Text.Options.strings()
        |> MapSet.new()

      _auto ->
        auto_stopwords(options)
    end
  end

  @doc """
  The well-formed term entries of `terms`: maps with a valid string
  `:term`, a `:weight` in `0..1`, and `:count` and `:kind` keys. `[]`
  for anything that is not a list; an improper list ends the walk.

  """
  @spec term_entries(term()) :: [map()]
  def term_entries([%{term: term, weight: weight, count: _, kind: _} = entry | rest])
      when is_number(weight) and weight >= 0 and weight <= 1 do
    if Text.Options.string?(term) do
      [entry | term_entries(rest)]
    else
      term_entries(rest)
    end
  end

  def term_entries([_other | rest]) do
    term_entries(rest)
  end

  def term_entries(_end_of_list) do
    []
  end

  # ---- internals --------------------------------------------------------

  defp stopwords?(stopwords) do
    stopwords in [:auto, :none] or is_list(stopwords) or is_struct(stopwords, MapSet) or
      match?({:extend, extras} when is_list(extras), stopwords)
  end

  defp auto_stopwords(options) do
    language = Keyword.get(options, :language)

    if language && Text.Stopwords.available?(language) do
      Text.Stopwords.for(language)
    else
      MapSet.new()
    end
  end

  defp extend_stopwords(options, extras) do
    language = Keyword.get(options, :language)

    if language && Text.Stopwords.available?(language) do
      Text.Stopwords.extend(language, extras)
    else
      extras
      |> Text.Options.strings()
      |> MapSet.new()
    end
  end

  # `unicode_string`'s sentence segmenter treats newlines as sentence
  # boundaries (per UAX #29), which spuriously fragments multi-line
  # input pasted from documents. Collapse all whitespace runs to a
  # single space before segmenting.
  defp normalise_whitespace(text) do
    String.replace(text, ~r/\s+/u, " ")
  end

  defp split_into_sentences(text, nil) do
    text
    |> normalise_whitespace()
    |> Segment.sentences()
  end

  defp split_into_sentences(text, locale) when is_binary(locale) do
    text
    |> normalise_whitespace()
    |> Segment.sentences(locale: locale)
  end

  defp split_words(text, nil) do
    Segment.words(text)
  end

  defp split_words(text, locale) when is_binary(locale) do
    Segment.words(text, locale: locale)
  end

  defp maybe_fold(tokens, false) do
    tokens
  end

  defp maybe_fold(tokens, true) do
    Enum.map(tokens, &String.downcase/1)
  end

  defp kind_for(1) do
    :word
  end

  defp kind_for(_) do
    :phrase
  end
end
