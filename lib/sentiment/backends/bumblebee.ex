defmodule Text.Sentiment.Backends.Bumblebee do
  @moduledoc """
  Neural sentiment backend backed by
  [Bumblebee](https://hex.pm/packages/bumblebee).

  Loads a pre-trained multilingual sentiment classifier from Hugging
  Face and serves predictions via `Nx.Serving`. The default model is
  [`cardiffnlp/twitter-xlm-roberta-base-sentiment`](https://huggingface.co/cardiffnlp/twitter-xlm-roberta-base-sentiment),
  an XLM-RoBERTa model fine-tuned on multilingual Twitter data
  (English, French, German, Italian, Spanish, Portuguese, Arabic, and
  Hindi by training, with reasonable transfer to many more languages
  via the underlying multilingual base).

  This backend is **opt-in**:

  * The `:bumblebee` and `:exla` Hex packages must be added as
    dependencies of the host application.

  * Either pass `backend: Text.Sentiment.Backends.Bumblebee` to
    `Text.Sentiment.analyze/2`, or set the application config:

        config :text, :sentiment_backend, Text.Sentiment.Backends.Bumblebee

  ### Cold start

  The first call to `analyze/2` downloads the model weights (~280 MB
  on disk) from Hugging Face, traces the inference graph through
  Bumblebee, and compiles it under EXLA (or `Nx.Defn.Evaluator` if
  EXLA is not loaded). Expect a 10–30 second cold start. Subsequent
  calls in the same VM run in single-digit milliseconds — the compiled
  serving is cached in `Text.Cache`.

  For production deployments where cold start is unacceptable, start
  a named serving process at boot via
  `Bumblebee.Text.text_classification/3` + `Nx.Serving.start_link/1`,
  then pass `serving: <name>` to `analyze/2` to skip the cache
  entirely.

  ### Tokenizer override

  Some fine-tuned models on Hugging Face ship without the
  `tokenizer.json` Bumblebee expects — they have only the raw
  SentencePiece or WordPiece data. The default Cardiff sentiment
  model is one of those, so this backend loads its tokenizer from
  the base `FacebookAI/xlm-roberta-base` repo instead. Other models
  fall through to "use the same repo as the model" by default.

  If you point `:model` at a fine-tune that itself lacks a
  `tokenizer.json`, pass `:tokenizer_repo` to point at a repo that
  has one (typically the base model the fine-tune was trained on).

  ### Result shape

  Returns the same map shape every backend produces:

  * `:label` — `:positive`, `:negative`, or `:neutral` (mapped from
    the model's textual labels).

  * `:compound` — `P(positive) − P(negative)`, in `[-1.0, +1.0]`.

  * `:scores` — the full per-label probability map, e.g.
    `%{positive: 0.86, neutral: 0.10, negative: 0.04}`.

  * `:backend` — `Text.Sentiment.Backends.Bumblebee`.

  * `:model` — the model id used for the prediction.

  Unlike the lexicon backend, no `:matched`/`:tokens` counts are
  included — the underlying model is opaque about which tokens it used.

  ### When there is no prediction

  Text that is not a valid UTF-8 string, and a model that cannot be
  loaded or run, give a `:neutral` result with a `:compound` of `0.0`
  and every score `0.0`. A model failure is also logged as a warning.
  Unknown options, and options with an invalid value, are ignored and
  the default applies.

  ### Language

  XLM-RoBERTa is intrinsically multilingual; no per-language routing
  is required. The `:language` option is accepted (for API consistency
  with the lexicon backend) but ignored by this backend; the language
  used at scoring time is reported in the result map for round-tripping.

  """

  if Code.ensure_loaded?(Bumblebee) do
    @behaviour Text.Sentiment.Backend

    @default_model "cardiffnlp/twitter-xlm-roberta-base-sentiment"

    # The Cardiff sentiment fine-tune ships `sentencepiece.bpe.model`
    # but not the `tokenizer.json` Bumblebee currently expects, so the
    # tokenizer has to be loaded from the base XLM-RoBERTa repo
    # instead. The mapping is per-model — for any other repo we fall
    # through to "load the tokenizer from the same repo as the model".
    @tokenizer_overrides %{
      "cardiffnlp/twitter-xlm-roberta-base-sentiment" => "FacebookAI/xlm-roberta-base"
    }

    @no_scores %{positive: 0.0, neutral: 0.0, negative: 0.0}

    @impl true
    def analyze(text, options \\ []) do
      options = Text.Options.keyword(options)

      if Text.Options.string?(text) do
        analyze_text(text, options)
      else
        result(:neutral, 0.0, @no_scores, options)
      end
    end

    defp analyze_text(text, options) do
      case Text.Serving.run(text, options, serving_config()) do
        {:ok, [_ | _] = predictions} -> predicted(predictions, options)
        _no_prediction -> result(:neutral, 0.0, @no_scores, options)
      end
    end

    defp predicted(predictions, options) do
      scores = predictions_to_scores(predictions)
      compound = Map.get(scores, :positive, 0.0) - Map.get(scores, :negative, 0.0)

      predictions
      |> top_label()
      |> label_with_thresholds(compound, label_thresholds(options))
      |> result(compound, scores, options)
    end

    defp result(label, compound, scores, options) do
      %{
        label: label,
        compound: compound,
        scores: scores,
        backend: __MODULE__,
        model: Text.Serving.model(options, serving_config()),
        language:
          options
          |> Keyword.get(:language)
          |> normalize_language()
      }
    end

    # ---- internal: serving ----------------------------------------------

    defp serving_config do
      %{
        owner: __MODULE__,
        model: @default_model,
        tokenizers: @tokenizer_overrides,
        compile: [batch_size: 1, sequence_length: 128],
        result: :predictions,
        build: &build_serving/3
      }
    end

    defp build_serving(model_info, tokenizer, options) do
      Bumblebee.Text.text_classification(
        model_info,
        tokenizer,
        [scores_function: :softmax] ++ options
      )
    end

    # ---- internal: result shaping --------------------------------------

    defp predictions_to_scores(predictions) do
      Map.new(predictions, fn %{label: label, score: score} ->
        {label_to_atom(label), score}
      end)
    end

    defp top_label(predictions) do
      predictions
      |> Enum.max_by(& &1.score)
      |> Map.fetch!(:label)
      |> label_to_atom()
    end

    # The Cardiff XLM-RoBERTa model uses lowercase string labels
    # ("positive", "negative", "neutral"). Normalise to the same
    # atoms the lexicon backend emits.
    defp label_to_atom("positive") do
      :positive
    end

    defp label_to_atom("negative") do
      :negative
    end

    defp label_to_atom("neutral") do
      :neutral
    end

    defp label_to_atom("LABEL_0") do
      :negative
    end

    defp label_to_atom("LABEL_1") do
      :neutral
    end

    defp label_to_atom("LABEL_2") do
      :positive
    end

    defp label_to_atom(other) when is_binary(other) do
      other
      |> String.downcase()
      |> String.to_existing_atom()
    rescue
      # Never mint a new atom from a model-supplied label.
      ArgumentError -> :neutral
    end

    # The model's argmax label and the compound-score-derived label can
    # disagree near the threshold — when the top-scoring class is
    # `:neutral` but `compound` is far from zero, prefer compound for
    # consistency with the lexicon backend's threshold logic.
    defp label_with_thresholds(top_label, compound, {pos_t, neg_t}) do
      cond do
        compound >= pos_t -> :positive
        compound <= neg_t -> :negative
        top_label == :positive and compound < pos_t -> :neutral
        top_label == :negative and compound > neg_t -> :neutral
        true -> top_label
      end
    end

    defp label_thresholds(options) do
      pos = Text.Options.get(options, :positive_threshold, 0.05, &is_number/1)
      neg = Text.Options.get(options, :negative_threshold, -0.05, &is_number/1)
      {pos, neg}
    end

    defp normalize_language(nil) do
      nil
    end

    defp normalize_language(input) do
      Text.Language.normalize(input)
    end

    @doc """
    Drops the cached `Nx.Serving` for the given model (or all models).

    Useful in tests, or when switching defn-options at runtime.

    ### Arguments

    * `model` — a model id string. Defaults to the package default
      (`#{@default_model}`). Pass `:all` to drop every cached
      serving. Anything else drops nothing.

    ### Returns

    * `:ok`.

    ### Example

        iex> Text.Sentiment.Backends.Bumblebee.reset("no-such/model")
        :ok

    """
    @spec reset(String.t() | :all) :: :ok
    def reset(model \\ @default_model) do
      Text.Serving.reset(__MODULE__, model)
    end
  else
    def analyze(_text, _options \\ []) do
      raise """
      Text.Sentiment.Backends.Bumblebee requires the :bumblebee dependency.

      Add it to your mix.exs:

          {:bumblebee, "~> 0.8"},
          {:exla, "~> 1.0"}

      Then run `mix deps.get`. See the Text.Sentiment.Backends.Bumblebee
      moduledoc for usage.
      """
    end
  end
end
