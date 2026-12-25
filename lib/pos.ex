defmodule Text.POS do
  @moduledoc """
  Part-of-speech tagging via [Bumblebee](https://hex.pm/packages/bumblebee).

  Exposes `tag/2` which assigns a part-of-speech label
  (`:noun`, `:verb`, `:adj`, …) to every word in an input sentence.
  Backed by a pre-trained transformer loaded through Bumblebee's
  `token_classification/3` serving — the default model is
  [`vblagoje/bert-english-uncased-finetuned-pos`](https://huggingface.co/vblagoje/bert-english-uncased-finetuned-pos),
  whose labels are the Universal Dependencies part-of-speech tags.

  ### Optional dependency

  POS tagging requires the `:bumblebee` and (recommended) `:exla`
  Hex packages. They are declared as optional dependencies of
  `:text`; add them to your application's `mix.exs` to enable this
  module:

      {:bumblebee, "~> 0.8"},
      {:exla, "~> 1.0"}

  Without `:bumblebee`, calling `tag/2` raises with a clear "add
  these to your deps" message.

  ### Cold start and caching

  The first call to `tag/2` downloads the model (~440 MB for the
  default English model) from Hugging Face, traces the inference
  graph, and compiles it under EXLA. Subsequent calls hit an
  `Nx.Serving` cached in `Text.Cache` and run in single-digit
  milliseconds.

  For production, prefer starting a named serving at boot:

      serving = Bumblebee.Text.token_classification(model_info, tokenizer)
      {:ok, _pid} = Nx.Serving.start_link(serving: serving, name: MyApp.POS)

      Text.POS.tag("the cat sat", serving: MyApp.POS)

  ### Result shape

  `tag/2` returns one `{token, tag, score}` triple for each word. The
  model's Universal Dependencies or Penn Treebank label becomes one of
  `:noun` (proper nouns included), `:verb`, `:aux`, `:modal`, `:adj`,
  `:adv`, `:pron`, `:det`, `:prep`, `:conj`, `:num`, `:part`,
  `:interj`, `:sym` and `:punct`, or `:unknown` when the label is in
  neither set.

  ### Languages

  The default model is English-only. For multilingual POS, supply
  a `:model` option pointing to a multilingual checkpoint — for
  example, `"QCRI/bert-base-multilingual-cased-pos-english"` for
  English, or one of the language-specific BERT POS models on
  Hugging Face. The result shape is the same; only the tag
  vocabulary changes.

  """

  @compile {:no_warn_undefined, [Bumblebee, Bumblebee.Text, EXLA, Nx.Serving]}

  @default_model "vblagoje/bert-english-uncased-finetuned-pos"

  @typedoc "A single token-and-tag entry in the result list."
  @type tagged_token :: {String.t(), atom(), float()}

  if Code.ensure_loaded?(Bumblebee) do
    # Some Hugging Face fine-tunes ship without the Rust-compatible
    # `tokenizer.json` Bumblebee expects — they only have the raw
    # WordPiece/BPE files. The override maps each such fine-tune to a
    # base-model repo that does have the right tokenizer file. Models
    # not in the table use their own repo as both model and tokenizer
    # source.
    @tokenizer_overrides %{
      "vblagoje/bert-english-uncased-finetuned-pos" => "google-bert/bert-base-uncased"
    }

    # The default model labels words with the Universal Dependencies
    # tags; other English models use the Penn Treebank ones. Both map to
    # the same coarse atoms. A label in neither is looked up in
    # `@label_prefixes`, then as an existing atom.
    @labels %{
      "ADJ" => :adj,
      "ADP" => :prep,
      "ADV" => :adv,
      "AUX" => :aux,
      "CCONJ" => :conj,
      "CONJ" => :conj,
      "DET" => :det,
      "INTJ" => :interj,
      "NOUN" => :noun,
      "NUM" => :num,
      "PART" => :part,
      "PRON" => :pron,
      "PROPN" => :noun,
      "PUNCT" => :punct,
      "SCONJ" => :conj,
      "SYM" => :sym,
      "VERB" => :verb,
      "X" => :unknown,
      "IN" => :prep,
      "TO" => :prep,
      "CC" => :conj,
      "UH" => :interj,
      "CD" => :num,
      "MD" => :modal,
      "PDT" => :det,
      "WDT" => :det,
      "WP" => :pron,
      "WP$" => :pron,
      "WRB" => :adv,
      "EX" => :pron,
      "RP" => :part,
      "POS" => :part,
      "." => :punct,
      "," => :punct,
      ":" => :punct,
      "(" => :punct,
      ")" => :punct,
      "-LRB-" => :punct,
      "-RRB-" => :punct,
      "``" => :punct,
      "''" => :punct
    }

    # The inflected Penn Treebank tags, such as `NNS` and `VBD`.
    @label_prefixes [
      {"NN", :noun},
      {"VB", :verb},
      {"JJ", :adj},
      {"RB", :adv},
      {"PRP", :pron},
      {"DT", :det}
    ]

    @doc """
    Returns the part-of-speech tags for `text`.

    ### Arguments

    * `text` is a UTF-8 binary.

    ### Options

    * `:model` — the Hugging Face model id to use. Defaults to
      `"#{@default_model}"`. Any sequence-tagging checkpoint
      compatible with `Bumblebee.Text.token_classification/3`
      works.

    * `:serving` — the name of a running `Nx.Serving` process, or an
      `Nx.Serving` struct, to use instead of a serving cached in
      `Text.Cache`. Useful in production, especially for sharing a
      single serving across an application.

    * `:compile` — defn-compilation options for the model. Defaults
      to `[batch_size: 1, sequence_length: 128]`.

    ### Returns

    * A list of `{token, tag, score}` triples, one for each word.
      Neighbouring words with the same tag share one score.

    An empty list is also returned for a `text` that is not a valid
    UTF-8 string, and when the model cannot be loaded or run, in which
    case the reason is logged as a warning. Unknown options, and options
    with an invalid value, are ignored and the default applies.

    ### Examples

    ```elixir
    Text.POS.tag("the cat sat")
    #=> [{"the", :det, 0.99}, {"cat", :noun, 0.98}, {"sat", :verb, 0.97}]

    Text.POS.tag("the cat sat", serving: MyApp.POS)
    #=> [{"the", :det, 0.99}, {"cat", :noun, 0.98}, {"sat", :verb, 0.97}]
    ```

    """
    @spec tag(String.t(), keyword()) :: [tagged_token()]
    def tag(text, options \\ []) do
      if Text.Options.string?(text) do
        tag_text(text, Text.Options.keyword(options))
      else
        []
      end
    end

    defp tag_text(text, options) do
      case Text.Serving.run(text, options, serving_config()) do
        {:ok, entities} -> Enum.flat_map(entities, &to_tagged_tokens(&1, text))
        :error -> []
      end
    end

    # The serving groups neighbouring words that have the same label, so
    # a group is split back into its words.
    defp to_tagged_tokens(entity, text) do
      tag = label_to_atom(entity.label)

      entity
      |> surface_form(text)
      |> String.split()
      |> Enum.map(&{&1, tag, entity.score})
    end

    # The words as they are in `text`: the phrase of an uncased model is
    # in lower case. A tokenizer without offsets gives only the phrase.
    defp surface_form(%{start: first, end: last, phrase: phrase}, text)
         when is_integer(first) and is_integer(last) and first >= 0 and last > first and
                last <= byte_size(text) do
      form = binary_part(text, first, last - first)

      if String.valid?(form) do
        form
      else
        phrase
      end
    end

    defp surface_form(entity, _text) do
      entity.phrase
    end

    @doc """
    Drops the cached `Nx.Serving` for the given model (or all models).

    ### Arguments

    * `model` is the Hugging Face model id whose cached serving should
      be dropped, or `:all` to drop every cached serving. Defaults to
      the default model `"#{@default_model}"`. Anything else drops
      nothing.

    ### Returns

    * `:ok`.

    ### Examples

    ```elixir
    Text.POS.reset()
    #=> :ok

    Text.POS.reset("QCRI/bert-base-multilingual-cased-pos-english")
    #=> :ok

    Text.POS.reset(:all)
    #=> :ok
    ```

    """
    @spec reset(String.t() | :all) :: :ok
    def reset(model \\ @default_model) do
      Text.Serving.reset(__MODULE__, model)
    end

    # ---- internal -----------------------------------------------------

    defp serving_config do
      %{
        owner: __MODULE__,
        model: @default_model,
        tokenizers: @tokenizer_overrides,
        compile: [batch_size: 1, sequence_length: 128],
        result: :entities,
        build: &build_serving/3
      }
    end

    defp build_serving(model_info, tokenizer, options) do
      Bumblebee.Text.token_classification(
        model_info,
        tokenizer,
        [aggregation: :same] ++ options
      )
    end

    defp label_to_atom(label) when is_binary(label) do
      Map.get(@labels, label) || match_label_prefix(label) || safe_label_atom(label)
    end

    # Never mint a new atom from a model-supplied label. An unrecognised
    # tag that has no existing atom collapses to `:unknown`.
    defp safe_label_atom(label) do
      label
      |> String.downcase()
      |> String.to_existing_atom()
    rescue
      ArgumentError -> :unknown
    end

    defp match_label_prefix(label) do
      Enum.find_value(@label_prefixes, fn {prefix, atom} ->
        if String.starts_with?(label, prefix) do
          atom
        end
      end)
    end
  else
    def tag(_text, _options \\ []) do
      raise """
      Text.POS.tag/2 requires the :bumblebee dependency to load the
      default model #{@default_model}.

      Add to your mix.exs:

          {:bumblebee, "~> 0.8"},
          {:exla, "~> 1.0"}

      Then run `mix deps.get`.
      """
    end
  end
end
