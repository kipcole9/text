defmodule Text.Sentiment.Lexicon do
  @moduledoc """
  Lexicon-based sentiment scoring.

  Scores a piece of text by looking up each token in a polarity lexicon
  (a map from `t:String.t/0` to a numeric score), summing the matched
  scores, and optionally adjusting for nearby negators and intensifiers.

  This module is the deterministic engine underneath `Text.Sentiment`.
  Most callers use the higher-level facade; this one is exposed for
  callers who want to plug in a custom lexicon (an industry-specific
  vocabulary, a non-AFINN translation, an emoji lexicon, etc.).

  ### Score semantics

  The default English lexicon (AFINN-165) uses integer scores in
  `-5..+5`, with `0` reserved for neutral terms. Sums of these are
  unbounded; the engine returns the raw sum plus a normalised
  compound score in `[-1.0, +1.0]` derived via the formula

      compound = sum / sqrt(sum² + α)

  with `α = 15` (matching VADER's normalisation). This tames the
  range without saturating too quickly: a sum of `5` yields about
  `+0.79`, a sum of `15` yields about `+0.97`, and a sum of `0`
  yields exactly `0.0`.

  ### Negation and intensifier handling

  Two simple, well-understood adjustments are applied during scoring:

  * **Negation**: when one of the configured negation tokens (`"not"`,
    `"never"`, `"no"`, etc.) appears in the `:negation_window` tokens
    immediately preceding a polarity-bearing token, that token's score
    is multiplied by `-0.74` (the VADER scalar). This is a deliberate
    over-correction that captures the intuition that negation usually
    flips polarity but rarely with full magnitude.

  * **Intensifiers**: when one of the configured intensifier tokens
    (`"very"`, `"extremely"`, etc.) immediately precedes a
    polarity-bearing token, that token's score is multiplied by `1.293`.
    Diminishers (`"slightly"`, `"barely"`) similarly multiply by
    `0.707`. Both scalars come from VADER and are tunable via
    `:intensifier_boost` and `:diminisher_factor`.

  These rules are deliberately limited — they don't handle multi-word
  negation, sarcasm, or domain-specific reversals. For higher-quality
  multilingual sentiment, see the planned Bumblebee-backed adapter.

  ### Elision

  UAX #29 word segmentation keeps a Romance-language elision clitic and
  its following word as a single token (`j'adore`, `l'amour`, `dell'arte`).
  Because the lexicon keys on the bare content word, the engine strips a
  leading elision clitic before lookup so the content word still scores.
  English contractions (`won't`, `it's`) are left intact, so negator
  matching is unaffected. Disable with `elision: false`.

  """

  alias Text.Segment

  @default_negation_window 3
  @default_negation_scalar -0.74
  @default_intensifier_boost 1.293
  @default_diminisher_factor 0.707
  @compound_alpha 15

  @typedoc "A polarity lexicon: token → numeric score."
  @type lexicon :: %{String.t() => number()}

  @typedoc "The structured result returned by `score/3`."
  @type result :: %{
          sum: float(),
          compound: float(),
          label: :positive | :negative | :neutral,
          tokens: non_neg_integer(),
          matched: non_neg_integer()
        }

  # Romance-language elision clitics that attach to the following word with
  # an apostrophe (`j'adore`, `l'amour`, `qu'il`, `dell'arte`). UAX #29 word
  # segmentation keeps the clitic and the content word as a single token, so
  # a direct lexicon lookup of `j'adore` misses even though `adore` is a
  # scored term. When the segment *before* the apostrophe is one of these
  # clitics, we score the content word *after* it instead.
  #
  # The whitelist is deliberately restricted to clitics so English
  # contractions are never split: `won't`, `it's`, `can't` keep their
  # apostrophe token intact (their leading segment — `won`, `it`, `can` —
  # is not a clitic), preserving negator matching and avoiding false hits.
  @elision_clitics MapSet.new(~w[
                       c d j l m n s t un qu gl
                       dell all nell sull dall coll
                       quest quell sant bell grand tutt
                       jusqu lorsqu puisqu quoiqu presqu quelqu
                     ])

  @apostrophes ["'", "’"]

  @doc """
  Scores `text` against `lexicon`.

  ### Arguments

  * `text` is a UTF-8 string.

  * `lexicon` is a map from token to numeric score. Tokens are matched
    after the same case-folding the engine applies to `text` (lowercase
    by default; see `:fold_case`).

  ### Options

  * `:tokenizer` — a one-arg function from string to token list.
    Defaults to `&Text.Segment.words/1`.

  * `:fold_case` — `true` (default) lowercases tokens before lookup.
    Set `false` if your lexicon is case-sensitive.

  * `:negators` — a list of tokens that, when seen in the
    `:negation_window` tokens preceding a polarity-bearing token, flip
    its score. Defaults to a small set of English negators
    (`"not"`, `"never"`, `"no"`, `"none"`, `"nobody"`, `"nor"`,
    `"neither"`, `"cannot"`, `"can't"`, `"don't"`, `"isn't"`, `"won't"`,
    `"wasn't"`).

  * `:intensifiers` — a list of tokens that, when immediately
    preceding a polarity-bearing token, boost its score. Defaults to a
    small set of English intensifiers.

  * `:diminishers` — a list of tokens that, when immediately preceding
    a polarity-bearing token, dampen its score. Defaults to a small
    set of English diminishers.

  * `:negation_window` — how many preceding tokens to scan for a
    negator. Defaults to `3`.

  * `:negation_scalar` — multiplier applied when a negator is found.
    Defaults to `-0.74`.

  * `:intensifier_boost` — multiplier applied when an intensifier is
    found. Defaults to `1.293`.

  * `:diminisher_factor` — multiplier applied when a diminisher is
    found. Defaults to `0.707`.

  * `:positive_threshold`, `:negative_threshold` — compound-score
    cutoffs for the `:label` field. Defaults to `0.05` and `-0.05`.

  * `:elision` — `true` (default) scores the content word inside a
    Romance-language elided token (`j'adore` → `adore`, `l'amour` →
    `amour`) when the segment before the apostrophe is a known elision
    clitic. English contractions (`won't`, `it's`) are never split.
    Set `false` to disable.

  ### Returns

  A `t:result/0` struct with:

  * `:sum` — the raw sum of matched (and adjusted) lexicon scores.

  * `:compound` — the normalised score in `[-1.0, +1.0]`.

  * `:label` — `:positive`, `:negative`, or `:neutral` based on the
    threshold cutoffs.

  * `:tokens` — total token count after tokenisation.

  * `:matched` — number of tokens that hit the lexicon.

  Text that is not a valid UTF-8 string scores as `""` (a neutral
  result with no tokens), a `lexicon` that is not a map scores as an
  empty lexicon, and lexicon entries whose score is not a number are
  ignored. Unknown options, and options with an invalid value, are
  ignored and the default applies; tokens the `:tokenizer` returns
  that are not valid UTF-8 strings are dropped.

  ### Examples

      iex> lexicon = %{"good" => 3, "bad" => -3, "great" => 4}
      iex> result = Text.Sentiment.Lexicon.score("This is a good day", lexicon)
      iex> result.label
      :positive

      iex> lexicon = %{"good" => 3, "bad" => -3}
      iex> result = Text.Sentiment.Lexicon.score("not a bad outcome", lexicon)
      iex> result.label
      :positive

      iex> lexicon = %{"adore" => 3}
      iex> result = Text.Sentiment.Lexicon.score("J'adore ce livre", lexicon)
      iex> {result.matched, result.label}
      {1, :positive}

  """
  @spec score(String.t(), lexicon(), keyword()) :: result()
  def score(text, lexicon, options \\ []) do
    text = valid_text(text)
    lexicon = valid_lexicon(lexicon)
    options = Text.Options.keyword(options)

    tokenizer = Text.Options.get(options, :tokenizer, &Segment.words/1, &is_function(&1, 1))
    fold_case? = Text.Options.boolean(options, :fold_case, true)
    elision? = Text.Options.boolean(options, :elision, true)

    adjustments = %{
      negators: token_set(options, :negators, default_negators()),
      intensifiers: token_set(options, :intensifiers, default_intensifiers()),
      diminishers: token_set(options, :diminishers, default_diminishers()),
      window: Text.Options.get(options, :negation_window, @default_negation_window, &window?/1),
      negation_scalar: number(options, :negation_scalar, @default_negation_scalar),
      boost: number(options, :intensifier_boost, @default_intensifier_boost),
      diminish: number(options, :diminisher_factor, @default_diminisher_factor)
    }

    pos_threshold = number(options, :positive_threshold, 0.05)
    neg_threshold = number(options, :negative_threshold, -0.05)

    tokens =
      text
      |> tokenizer.()
      |> Text.Options.strings()
      |> maybe_fold(fold_case?)

    # A tuple, so that the tokens before each scored token are reached
    # in constant time rather than by walking the list.
    token_tuple = List.to_tuple(tokens)

    {sum, matched} =
      tokens
      |> Enum.with_index()
      |> Enum.reduce({0.0, 0}, fn {token, idx}, {sum, matched} ->
        case lookup(lexicon, token, elision?) do
          base when is_number(base) ->
            {sum + adjust(base, token_tuple, idx, adjustments), matched + 1}

          _none ->
            {sum, matched}
        end
      end)

    compound = sum / :math.sqrt(sum * sum + @compound_alpha)

    label =
      cond do
        compound >= pos_threshold -> :positive
        compound <= neg_threshold -> :negative
        true -> :neutral
      end

    %{
      sum: sum * 1.0,
      compound: compound,
      label: label,
      tokens: length(tokens),
      matched: matched
    }
  end

  defp valid_text(text) do
    if Text.Options.string?(text) do
      text
    else
      ""
    end
  end

  defp valid_lexicon(lexicon) when is_map(lexicon) do
    lexicon
  end

  defp valid_lexicon(_lexicon) do
    %{}
  end

  defp token_set(options, key, default) do
    options
    |> Text.Options.get(key, default, &is_list/1)
    |> Text.Options.strings()
    |> MapSet.new()
  end

  defp number(options, key, default) do
    Text.Options.get(options, key, default, &is_number/1)
  end

  defp window?(window) do
    is_integer(window) and window >= 0
  end

  defp adjust(base, token_tuple, idx, adjustments) do
    base
    |> apply_intensifier(token_tuple, idx, adjustments)
    |> apply_negation(token_tuple, idx, adjustments)
  end

  # ---- internal: lexicon lookup ------------------------------------------

  defp lookup(lexicon, token, elision?) do
    score = Map.get(lexicon, token)

    if is_nil(score) and elision? do
      elided_score(lexicon, token)
    else
      score
    end
  end

  # Split off a single leading elision clitic and score the remainder.
  defp elided_score(lexicon, token) do
    case String.split(token, @apostrophes, parts: 2) do
      [clitic, rest] when rest != "" ->
        if MapSet.member?(@elision_clitics, String.downcase(clitic)) do
          Map.get(lexicon, rest)
        else
          nil
        end

      _ ->
        nil
    end
  end

  # ---- internal: scoring adjustments -------------------------------------

  # Dialyzer can't trace the opacity of MapSets passed through helper
  # function args; the call sites build them via `MapSet.new/1` at the
  # public entry point.
  @dialyzer {:nowarn_function, apply_intensifier: 4, negator_before?: 4}
  defp apply_intensifier(base, _token_tuple, 0, _adjustments) do
    base
  end

  defp apply_intensifier(base, token_tuple, idx, adjustments) do
    previous = elem(token_tuple, idx - 1)

    cond do
      MapSet.member?(adjustments.intensifiers, previous) -> base * adjustments.boost
      MapSet.member?(adjustments.diminishers, previous) -> base * adjustments.diminish
      true -> base
    end
  end

  defp apply_negation(value, token_tuple, idx, adjustments) do
    start = max(idx - adjustments.window, 0)

    if negator_before?(token_tuple, start, idx, adjustments.negators) do
      value * adjustments.negation_scalar
    else
      value
    end
  end

  # Whether a negator is among the tokens at `position..(idx - 1)`.
  defp negator_before?(_token_tuple, position, idx, _negators) when position >= idx do
    false
  end

  defp negator_before?(token_tuple, position, idx, negators) do
    MapSet.member?(negators, elem(token_tuple, position)) or
      negator_before?(token_tuple, position + 1, idx, negators)
  end

  defp maybe_fold(tokens, false) do
    tokens
  end

  defp maybe_fold(tokens, true) do
    Enum.map(tokens, &String.downcase/1)
  end

  # ---- defaults ----------------------------------------------------------

  defp default_negators do
    ~w[
      not never no none nobody nor neither
      cannot can't dont don't isn't wasn't aren't weren't
      won't wouldn't shouldn't couldn't doesn't didn't hasn't haven't hadn't
    ]
  end

  defp default_intensifiers do
    ~w[
      absolutely amazingly completely especially extraordinarily
      extremely highly hugely incredibly intensely particularly
      really remarkably so terribly totally tremendously truly
      uber utterly very
    ]
  end

  defp default_diminishers do
    ~w[
      almost barely hardly less merely partly partially
      rather scarcely slightly somewhat sort kind kinda sorta
    ]
  end
end
