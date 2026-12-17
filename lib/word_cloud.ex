defmodule Text.WordCloud do
  @moduledoc """
  Builds a weighted list of terms suitable for rendering as a word cloud.

  The function returns a list of `%{term, weight, count, kind}` maps
  sorted by `:weight` (descending). The top term always has weight
  `1.0`; every other weight is normalised relative to it. Visual
  layout — placing the words on a canvas — is handled separately by
  `Text.WordCloud.Layout`.

  Supports several scoring algorithms via the `:scoring` option;
  `:yake` (the default) requires no reference corpus and is
  multilingual by construction. See the `Text.WordCloud.Backends.*`
  modules for the catalogue.

  Multilingual end-to-end:

  * Tokenisation runs through `Text.Segment.words/2` (Unicode UAX #29).

  * Sentence segmentation uses `Text.Segment.sentences/2`.

  * Stopwords come from the bundled `Text.Stopwords` (~60 languages)
    via the `:stopwords` option.

  * Language is auto-detected with `Text.Language.Classifier.Fasttext`
    when `:language` is unset, falling back to no language-specific
    behaviour if the classifier is not available.

  """

  alias Text.WordCloud.Backends

  @typedoc "A scored term, ready for rendering."
  @type term_entry :: %{
          term: String.t(),
          weight: float(),
          count: pos_integer(),
          kind: :word | :phrase
        }

  @builtin_backends %{
    yake: Backends.YAKE,
    frequency: Backends.Frequency,
    rake: Backends.RAKE,
    text_rank: Backends.TextRank,
    tf_idf: Backends.TFIDF,
    key_bert: Backends.KeyBERT
  }

  @doc """
  Returns a weighted list of terms for `text` suitable for word-cloud rendering.

  ### Arguments

  * `text` is a UTF-8 string or a list of strings. A list is treated
    as a corpus of independent documents.

  ### Options

  * `:scoring` — `:yake` (default), `:frequency`, `:tf_idf`, `:rake`,
    `:text_rank`, `:key_bert`, or any module implementing
    `Text.WordCloud.Backend`.

  * `:max_terms` — cap on returned entries. Default `100`.

  * `:min_count` — drop terms occurring fewer times than this.
    Default `1`.

  * `:ngram_range` — `{min, max}` token length for candidate terms.
    Default depends on backend (`{1, 3}` for YAKE, `{1, 1}` for
    Frequency).

  * `:language` — atom, BCP-47 string, or `Localize.LanguageTag`.
    Default `nil` (no language-specific behaviour). Pass
    `{:auto, model}` to auto-detect via a pre-loaded
    `Text.Language.Classifier.Fasttext.Model` — the orchestrator
    does not load the fastText model itself, so callers wanting
    detection load it once at boot and hand it in.

  * `:stopwords` — `:auto` (use the bundled list for the resolved
    language; default), `:none`, a list, a `MapSet`, or
    `{:extend, [extra]}` to add to the bundled list.

  * `:case_fold` — boolean, default `true`.

  * `:stem` — boolean, default `false`. When `true`, candidate terms
    are bucketed by their Snowball stem so morphological variants
    (`demolish`, `demolished`, `demolishing`) collapse
    into a single entry. The most-frequent surface form represents
    the bucket; counts and raw scores are summed across members.
    Requires the optional `:text_stemmer` dependency. The stemmer
    language defaults to the resolved `:language`; override with
    `:stem_language`.

  * `:stem_language` — atom override for the stemmer language. Useful
    when the corpus language differs from the bucketing language
    (e.g. mixed-language text where you want only English variants
    consolidated). Defaults to `:language`.

  * `:include` — `:all` (default), `:words` only, or `:phrases` only.

  * `:reference_corpus` — used by `:tf_idf` and `:log_likelihood`.

  ### Returns

  * A list of `%{term, weight, count, kind}` maps sorted by `:weight`
    descending. The top entry has `weight: 1.0`. `[]` when `text` is
    neither a valid UTF-8 string nor a list; list elements that are
    not valid UTF-8 strings are ignored.

  Unknown options, and options with an invalid value, are ignored and
  the default applies. `:stem` without a `:language` or
  `:stem_language` that `Text.Stemmer` supports is ignored; `:stem`
  without the `:text_stemmer` dependency raises `ArgumentError`, as
  `:key_bert` without `:bumblebee` does.

  ### Examples

      iex> text = "the cat sat on the mat. the cat ran. the cat slept."
      iex> [first | _] = Text.WordCloud.terms(text, scoring: :frequency, language: :en, max_terms: 3)
      iex> first.term
      "cat"

  """
  @spec terms(String.t() | [String.t()], keyword()) :: [term_entry()]
  def terms(text, options \\ []) do
    options = resolve_options(text, Text.Options.keyword(options))
    backend = resolve_backend(Keyword.fetch!(options, :scoring))

    text
    |> backend.score(options)
    |> maybe_bucket_by_stem(options)
    |> finalise(options)
  end

  @doc """
  Converts scored terms into the shape consumed by [d3-cloud](https://github.com/jasondavies/d3-cloud).

  d3-cloud expects an array of `{text, size}` records and runs its
  Wordle-style layout in the browser. This adapter maps each entry's
  `:weight` to a pixel font size using the same `:font_size_range`
  vocabulary as `Text.WordCloud.Layout`, so a server-rendered SVG and a
  client-rendered d3-cloud will scale identically.

  The original `:weight`, `:count`, and `:kind` fields are passed through
  unchanged. d3-cloud ignores them but exposes the full datum to its
  `text`, `fontSize`, `fontWeight`, and `rotate` callbacks, so consumers
  can read e.g. `d.count` for tooltips with no extra plumbing.

  ### Arguments

  * `terms` is the output of `Text.WordCloud.terms/2` (or any list of
    `%{term, weight, count, kind}` maps).

  ### Options

  * `:font_size_range` is a `{min, max}` pixel tuple. Weight `1.0` maps
    to `max`, weight `0.0` maps to `min`. Default `{12, 96}`.

  * `:scale` is `:linear` (default) or `:sqrt`. `:sqrt` produces
    area-proportional sizing, which is the convention most d3-cloud
    examples use. `:linear` matches `Text.WordCloud.Layout`'s behaviour.

  ### Returns

  * A list of `%{text, size, weight, count, kind}` maps sorted by
    `:size` descending. The `:text` and `:size` keys are what d3-cloud
    consumes; the rest are passed through for callbacks. `[]` when
    `terms` is not a list; entries that are not term maps with a
    string `:term` and a `:weight` in `0.0..1.0` are dropped.

  Unknown options, and options with an invalid value, are ignored and
  the default applies.

  ### Examples

      iex> terms = [
      ...>   %{term: "elixir", weight: 1.0, count: 5, kind: :word},
      ...>   %{term: "phoenix", weight: 0.5, count: 2, kind: :word}
      ...> ]
      iex> Text.WordCloud.to_d3_cloud(terms, font_size_range: {10, 100})
      [
        %{text: "elixir", size: 100.0, weight: 1.0, count: 5, kind: :word},
        %{text: "phoenix", size: 55.0, weight: 0.5, count: 2, kind: :word}
      ]

  """
  @spec to_d3_cloud([term_entry()], keyword()) :: [
          %{
            text: String.t(),
            size: float(),
            weight: float(),
            count: pos_integer(),
            kind: :word | :phrase
          }
        ]
  def to_d3_cloud(terms, options \\ []) do
    options = Text.Options.keyword(options)
    {min_fs, max_fs} = Text.Options.get(options, :font_size_range, {12, 96}, &font_size_range?/1)
    scale = Text.Options.get(options, :scale, :linear, [:linear, :sqrt])

    terms
    |> Text.WordCloud.Tokens.term_entries()
    |> Enum.map(fn %{term: t, weight: w, count: c, kind: k} ->
      %{text: t, size: size_for(w, min_fs, max_fs, scale), weight: w, count: c, kind: k}
    end)
    |> Enum.sort_by(& &1.size, :desc)
  end

  defp font_size_range?({min, max}) do
    is_number(min) and is_number(max) and min >= 0 and max >= min
  end

  defp font_size_range?(_range) do
    false
  end

  defp size_for(weight, min_fs, max_fs, :linear)
       when weight >= 0.0 and weight <= 1.0 do
    min_fs + weight * (max_fs - min_fs)
  end

  defp size_for(weight, min_fs, max_fs, :sqrt)
       when weight >= 0.0 and weight <= 1.0 do
    min_fs + :math.sqrt(weight) * (max_fs - min_fs)
  end

  # ---- options resolution ----------------------------------------------

  defp resolve_options(text, options) do
    options
    |> Keyword.merge(
      scoring: Text.Options.get(options, :scoring, :yake, &scoring?/1),
      max_terms: Text.Options.get(options, :max_terms, 100, &non_negative_integer?/1),
      min_count: Text.Options.get(options, :min_count, 1, &non_negative_integer?/1),
      include: Text.Options.get(options, :include, :all, [:all, :words, :phrases]),
      stem: Text.Options.boolean(options, :stem, false)
    )
    |> resolve_language(text)
    |> resolve_ngram_range()
  end

  defp scoring?(scoring) do
    Map.has_key?(@builtin_backends, scoring) or
      (is_atom(scoring) and Code.ensure_loaded?(scoring) and
         function_exported?(scoring, :score, 2))
  end

  defp non_negative_integer?(value) do
    is_integer(value) and value >= 0
  end

  defp resolve_language(options, text) do
    case Keyword.get(options, :language) do
      nil ->
        Keyword.put(options, :language, nil)

      {:auto, model} ->
        Keyword.put(options, :language, detect_language(text, model))

      explicit ->
        Keyword.put(options, :language, Text.Language.normalize(explicit))
    end
  end

  # Auto-detection requires a pre-loaded fastText `Model`. We use the
  # first non-empty document as the detection input — long enough to
  # be representative, short enough that the classifier runs in well
  # under a millisecond.
  defp detect_language(text, model) do
    text
    |> Text.WordCloud.Tokens.documents()
    |> detect_first(model)
  end

  defp detect_first([head | _], %Text.Language.Classifier.Fasttext.Model{} = model) do
    case Text.Language.Classifier.Fasttext.detect(head, model) do
      {:ok, detection} -> Text.Language.normalize(detection.language)
      _ -> nil
    end
  end

  defp detect_first(_documents, _model) do
    nil
  end

  # Per-backend default n-gram range. YAKE & RAKE & TextRank are
  # phrase-aware out of the box and benefit from the {1, 3} default;
  # Frequency is uninformative on phrases (the longest run wins for
  # spurious reasons), and TF-IDF on phrases needs reference corpora
  # large enough for phrases to recur — neither is the common case.
  defp resolve_ngram_range(options) do
    default =
      case Keyword.fetch!(options, :scoring) do
        :frequency -> {1, 1}
        :tf_idf -> {1, 1}
        _ -> {1, 3}
      end

    range =
      Text.Options.get(options, :ngram_range, default, &Text.WordCloud.Tokens.ngram_range?/1)

    Keyword.put(options, :ngram_range, range)
  end

  # `scoring?/1` has already checked that a module that is not a
  # built-in exports `score/2`.
  defp resolve_backend(scoring) do
    Map.get(@builtin_backends, scoring, scoring)
  end

  # ---- stemming bucketing ---------------------------------------------

  # `Text.Stemmer` is an optional dependency. The references inside
  # `bucket_by_stem/2` only run when `:stem` is true and the dep is
  # loaded; the compile-time AST walk still warns without this hint.
  @compile {:no_warn_undefined, [Text.Stemmer]}

  defp maybe_bucket_by_stem(scored, options) do
    if Keyword.fetch!(options, :stem) do
      bucket_by_stem(scored, resolve_stem_language!(options))
    else
      scored
    end
  end

  defp bucket_by_stem(scored, nil) do
    scored
  end

  # Group every candidate by the joined-stem-tuple of its tokens.
  # Within each bucket: pick the highest-count member's surface form
  # as the bucket label, sum counts, sum raw scores. Summing both
  # mirrors what `:frequency` does naturally — for other backends it
  # consolidates evidence across morphological variants, which is the
  # entire point of stemming for word clouds.
  defp bucket_by_stem(scored, language) do
    scored
    |> Enum.group_by(fn {term, _r, _c, _k} -> stem_key(term, language) end)
    |> Enum.map(fn {_key, members} ->
      total_count =
        members
        |> Enum.map(&elem(&1, 2))
        |> Enum.sum()

      total_raw =
        members
        |> Enum.map(&elem(&1, 1))
        |> Enum.sum()

      {best_term, _, _, kind} = Enum.max_by(members, fn {_, _, c, _} -> c end)
      {best_term, total_raw, total_count, kind}
    end)
  end

  # Stems each whitespace-separated token and joins them with ``
  # so phrases like `"machine learning"` and `"machines learning"`
  # bucket together (both stem to `"machinlearn"`) but never
  # collide with single-word stems.
  defp stem_key(term, language) do
    term
    |> String.split(" ", trim: true)
    |> Enum.map_join("", &Text.Stemmer.stem(&1, language))
  end

  # `:stem_language` falls back to `:language`. A missing `Text.Stemmer`
  # is a missing dependency, not invalid input, so it still raises; a
  # language the stemmer does not support returns `nil` and the terms
  # are not bucketed.
  defp resolve_stem_language!(options) do
    if not Code.ensure_loaded?(Text.Stemmer) do
      raise ArgumentError,
            ":stem requires the optional :text_stemmer dependency. " <>
              "Add `{:text_stemmer, \"~> 0.1\"}` to your mix.exs."
    end

    stem_language =
      options
      |> Keyword.get(:stem_language)
      |> normalise_language()

    language = stem_language || Keyword.fetch!(options, :language)

    if language in Text.Stemmer.supported_languages() do
      language
    else
      nil
    end
  end

  defp normalise_language(nil) do
    nil
  end

  defp normalise_language(language) do
    Text.Language.normalize(language)
  end

  # ---- finalisation ----------------------------------------------------

  defp finalise(scored, options) do
    min_count = Keyword.fetch!(options, :min_count)
    include = Keyword.fetch!(options, :include)
    max_terms = Keyword.fetch!(options, :max_terms)

    scored
    |> Enum.filter(fn {_term, _score, count, _kind} -> count >= min_count end)
    |> filter_kind(include)
    |> Enum.sort_by(fn {_term, score, _count, _kind} -> -score end)
    |> normalise()
    |> Enum.take(max_terms)
  end

  defp filter_kind(entries, :all) do
    entries
  end

  defp filter_kind(entries, :words) do
    Enum.filter(entries, &(elem(&1, 3) == :word))
  end

  defp filter_kind(entries, :phrases) do
    Enum.filter(entries, &(elem(&1, 3) == :phrase))
  end

  defp normalise([]) do
    []
  end

  defp normalise(entries) do
    {_, max_score, _, _} = hd(entries)

    case max_score do
      n when n in [0, 0.0] ->
        Enum.map(entries, fn {term, _, count, kind} ->
          %{term: term, weight: 0.0, count: count, kind: kind}
        end)

      _ ->
        Enum.map(entries, fn {term, score, count, kind} ->
          %{term: term, weight: score / max_score, count: count, kind: kind}
        end)
    end
  end
end
