defmodule Text.WordCloud.Backends.KeyBERT do
  @moduledoc """
  Neural keyword-extraction backend backed by
  [Bumblebee](https://hex.pm/packages/bumblebee).

  Implements [KeyBERT](https://github.com/MaartenGr/KeyBERT)-style
  scoring: embed the input document and each candidate phrase with a
  multilingual sentence-transformer, then rank candidates by cosine
  similarity to the document embedding. The intuition is that the
  best keyword candidates are the phrases whose meaning is closest
  to the document as a whole — exactly what neural sentence
  embeddings capture.

  This backend is **opt-in**:

  * The `:bumblebee` and (recommended) `:exla` Hex packages must be
    declared as dependencies of the host application.

  * Either pass `scoring: :key_bert` to `Text.WordCloud.terms/2`,
    or use this module directly.

  ### Cold start

  The first call downloads the default model (~470 MB —
  [`sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2`](https://huggingface.co/sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2),
  multilingual across ~50 languages) from Hugging Face, traces the
  inference graph, and compiles it under EXLA. Subsequent calls hit a
  `Nx.Serving` cached in `Text.Cache`. Pre-download via
  `mix text.download_models --keybert` if your production environment
  needs everything present at boot.

  ### When to use this backend

  KeyBERT typically produces the highest-quality output of any
  backend in this package — at the cost of a model download, GPU/EXLA
  compilation, and substantially higher per-call latency than YAKE!
  Use this when quality matters more than throughput, or when YAKE!'s
  statistical features struggle with very short or very domain-specific
  text.

  ### Options

  * `:model` — Hugging Face model id. Defaults to
    `"sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2"`.
    Any sentence-transformer model compatible with
    `Bumblebee.Text.text_embedding/3` works.

  * `:tokenizer_repo` — overrides the tokenizer source repo (rarely
    needed for sentence-transformer models, which ship complete
    tokenizers).

  * `:serving` — the name of a running `Nx.Serving` process, or an
    `Nx.Serving` struct, to use instead of a serving cached in
    `Text.Cache`. Recommended for production.

  * `:candidate_pool_size` — cap on the number of candidates
    embedded; large documents can produce hundreds of phrases and
    embedding all of them is wasteful. Defaults to `200`. Candidates
    are pre-filtered by raw frequency before embedding.

  * `:ngram_range` — `{min, max}` candidate length. Defaults to
    `{1, 3}`.

  Standard `Text.WordCloud` orchestrator options (`:language`,
  `:stopwords`, `:case_fold`, `:locale`) are honoured.

  There are no terms when the model cannot be loaded or run; the reason
  is logged as a warning.

  """

  # `Bumblebee` is an optional dependency. The references below live
  # inside `if Code.ensure_loaded?(Bumblebee) do` blocks, but the
  # compiler still walks the AST and warns about undefined modules
  # before the conditional is evaluated.
  @compile {:no_warn_undefined, [Bumblebee, Bumblebee.Text, EXLA, Nx.Serving]}

  @default_model "sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2"

  if Code.ensure_loaded?(Bumblebee) do
    @behaviour Text.WordCloud.Backend

    alias Text.WordCloud.Tokens

    @default_pool 200

    @impl true
    def score(input, options) do
      options = Tokens.options(options, {1, 3})
      {min_n, max_n} = Keyword.fetch!(options, :ngram_range)
      pool_size = Text.Options.get(options, :candidate_pool_size, @default_pool, &pool_size?/1)

      %{sentences: sentences} = Tokens.prepare(input, options)

      # Build the candidate pool: top-N by frequency, to keep the
      # number of model calls bounded.
      candidates =
        sentences
        |> Tokens.candidates(min_n, max_n)
        |> Tokens.count_candidates()
        |> Enum.sort_by(fn {_t, count, _kind} -> -count end)
        |> Enum.take(pool_size)

      case candidates do
        [] -> []
        [_ | _] -> score_candidates(input_text(input), candidates, options)
      end
    end

    defp score_candidates(text, candidates, options) do
      candidate_texts = Enum.map(candidates, fn {tokens, _c, _k} -> Enum.join(tokens, " ") end)

      case Text.Serving.run_all([text | candidate_texts], options, serving_config()) do
        {:ok, [doc_embedding | embeddings]} -> rank(candidates, doc_embedding, embeddings)
        :error -> []
      end
    end

    defp rank(candidates, doc_embedding, candidate_embeddings) do
      candidates
      |> Enum.zip(candidate_embeddings)
      |> Enum.map(fn {{tokens, count, kind}, embedding} ->
        score = cosine_similarity(doc_embedding, embedding)
        # Cosine sim is in [-1, 1]; shift to [0, 2] so the orchestrator's
        # max-normalisation produces sensible relative weights even when
        # the top candidate has only modest similarity.
        {Enum.join(tokens, " "), score + 1.0, count, kind}
      end)
    end

    # ---- internal: serving --------------------------------------------

    defp serving_config do
      %{
        owner: __MODULE__,
        model: @default_model,
        tokenizers: %{},
        compile: [batch_size: 16, sequence_length: 128],
        result: :embedding,
        build: &build_serving/3
      }
    end

    defp build_serving(model_info, tokenizer, options) do
      Bumblebee.Text.text_embedding(
        model_info,
        tokenizer,
        [output_attribute: :hidden_state, output_pool: :mean_pooling] ++ options
      )
    end

    # ---- internal: similarity -----------------------------------------

    defp cosine_similarity(a, b) do
      dot =
        a
        |> Nx.dot(b)
        |> Nx.to_number()

      norm_a =
        a
        |> Nx.pow(2)
        |> Nx.sum()
        |> Nx.sqrt()
        |> Nx.to_number()

      norm_b =
        b
        |> Nx.pow(2)
        |> Nx.sum()
        |> Nx.sqrt()
        |> Nx.to_number()

      denom = norm_a * norm_b

      if denom == 0.0 do
        0.0
      else
        dot / denom
      end
    end

    defp input_text(input) do
      input
      |> Tokens.documents()
      |> Enum.join("\n")
    end

    defp pool_size?(pool_size) do
      is_integer(pool_size) and pool_size >= 1
    end

    @doc """
    Drops the cached `Nx.Serving` for the given KeyBERT model.

    ### Arguments

    * `model` — a model id string. Defaults to the package default.
      Pass `:all` to drop every cached serving for this backend.
      Anything else drops nothing.

    ### Returns

    * `:ok`.

    ### Example

        iex> Text.WordCloud.Backends.KeyBERT.reset("no-such/model")
        :ok

    """
    @spec reset(String.t() | :all) :: :ok
    def reset(model \\ @default_model) do
      Text.Serving.reset(__MODULE__, model)
    end
  else
    def score(_input, _options) do
      raise """
      Text.WordCloud.Backends.KeyBERT requires the :bumblebee dependency
      to load the default model #{@default_model}.

      Add to your mix.exs:

          {:bumblebee, "~> 0.8"},
          {:exla, "~> 1.0"}

      Then run `mix deps.get`. See the Text.WordCloud.Backends.KeyBERT
      moduledoc for usage.
      """
    end
  end
end
