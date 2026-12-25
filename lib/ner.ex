defmodule Text.NER do
  @moduledoc """
  Named-entity recognition via [Bumblebee](https://hex.pm/packages/bumblebee).

  Identifies named entities (people, organisations, locations, …) in
  natural-language text and returns each as a span with type and
  confidence. Backed by Bumblebee's
  `Bumblebee.Text.token_classification/3` serving with span
  aggregation, loading a pre-trained transformer from Hugging Face.

  ### Default model

  The default is
  [`Davlan/bert-base-multilingual-cased-ner-hrl`](https://huggingface.co/Davlan/bert-base-multilingual-cased-ner-hrl),
  trained on 10 high-resource languages (Arabic, German, English,
  Spanish, French, Italian, Latvian, Dutch, Portuguese, Chinese)
  with the standard four-class CoNLL-2003 tag set:

  * `:per` — person

  * `:org` — organisation

  * `:loc` — location

  * `:misc` — miscellaneous

  Override with `:model` to use a language-specific or
  domain-specific NER model.

  ### Optional dependency

  Like `Text.POS`, NER requires the optional `:bumblebee` and
  `:exla` Hex packages. Without `:bumblebee`, `extract/2` raises
  with a helpful message.

  ### Cold start and caching

  First call downloads the model (~700 MB for the multilingual
  default) and traces the inference graph. Subsequent calls hit a
  serving cached in `Text.Cache`. For production, start a named
  serving at boot:

      serving = Bumblebee.Text.token_classification(model_info, tokenizer,
                  aggregation: :same)
      {:ok, _pid} = Nx.Serving.start_link(serving: serving, name: MyApp.NER)

      Text.NER.extract(text, serving: MyApp.NER)

  ### Result shape

      %Text.NER.Entity{
        text: "Barack Obama",
        type: :per,
        start: 0,
        end: 12,
        score: 0.99
      }

  Spans are byte offsets into the original input.

  """

  defmodule Entity do
    @moduledoc """
    A single named entity span.

    ### Fields

    * `text` — the span's surface text, exactly as it appeared in
      the input.

    * `type` — the entity category. Atoms drawn from the model's
      label set; the default model uses `:per`, `:org`, `:loc`, or
      `:misc`.

    * `start`, `end` — byte offsets of the span within the input.

    * `score` — the model's confidence in `[0.0, 1.0]`.

    """
    @type t :: %__MODULE__{
            text: String.t(),
            type: atom(),
            start: non_neg_integer(),
            end: non_neg_integer(),
            score: float()
          }

    defstruct [:text, :type, :start, :end, :score]
  end

  @compile {:no_warn_undefined, [Bumblebee, Bumblebee.Text, EXLA, Nx.Serving]}

  @default_model "Davlan/bert-base-multilingual-cased-ner-hrl"

  if Code.ensure_loaded?(Bumblebee) do
    # Some Hugging Face fine-tunes ship without the Rust-compatible
    # `tokenizer.json` Bumblebee expects — they only have the raw
    # WordPiece/BPE files. The override maps each such fine-tune to a
    # base-model repo that does have the right tokenizer file. Models
    # not in the table use their own repo as both model and tokenizer
    # source.
    @tokenizer_overrides %{
      "Davlan/bert-base-multilingual-cased-ner-hrl" => "google-bert/bert-base-multilingual-cased"
    }

    @doc """
    Extracts named entities from `text`.

    ### Arguments

    * `text` is a UTF-8 binary.

    ### Options

    * `:model` — the Hugging Face model id. Defaults to the
      multilingual `"#{@default_model}"`.

    * `:serving` — the name of a running `Nx.Serving` process, or an
      `Nx.Serving` struct, to use instead of a serving cached in
      `Text.Cache`.

    * `:compile` — defn-compilation options. Defaults to
      `[batch_size: 1, sequence_length: 256]`.

    * `:min_score` — filter out entities below this confidence.
      Defaults to `0.0` (keep everything).

    ### Returns

    * A list of `Text.NER.Entity` structs in document order.

    An empty list is also returned for a `text` that is not a valid
    UTF-8 string, and when the model cannot be loaded or run, in which
    case the reason is logged as a warning. Unknown options, and options
    with an invalid value, are ignored and the default applies.

    ### Examples

    ```elixir
    Text.NER.extract("Barack Obama visited Berlin.")
    #=> [
    #     %Text.NER.Entity{text: "Barack Obama", type: :per, start: 0, end: 12, score: 0.99},
    #     %Text.NER.Entity{text: "Berlin", type: :loc, start: 21, end: 27, score: 0.98}
    #   ]

    Text.NER.extract(text, min_score: 0.9, serving: MyApp.NER)
    #=> [%Text.NER.Entity{...}]
    ```

    """
    @spec extract(String.t(), keyword()) :: [Entity.t()]
    def extract(text, options \\ []) do
      if Text.Options.string?(text) do
        extract_text(text, Text.Options.keyword(options))
      else
        []
      end
    end

    defp extract_text(text, options) do
      min_score = Text.Options.get(options, :min_score, 0.0, &is_number/1)

      case Text.Serving.run(text, options, serving_config()) do
        {:ok, entities} -> scored_entities(entities, min_score)
        :error -> []
      end
    end

    defp scored_entities(entities, min_score) do
      entities
      |> Enum.filter(fn entity -> entity.score >= min_score end)
      |> Enum.map(&to_entity/1)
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
    Text.NER.reset()
    #=> :ok

    Text.NER.reset("dslim/bert-base-NER")
    #=> :ok

    Text.NER.reset(:all)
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
        compile: [batch_size: 1, sequence_length: 256],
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

    defp to_entity(raw) do
      %Entity{
        text: raw.phrase,
        type: type_to_atom(raw.label),
        start: raw.start,
        end: raw.end,
        score: raw.score
      }
    end

    # CoNLL-style labels are uppercase ("PER", "ORG", "LOC", "MISC")
    # often prefixed with B-/I- for span boundaries (handled by
    # Bumblebee's `aggregation: :same`). Normalise to lowercase atoms.
    defp type_to_atom(label) when is_binary(label) do
      label
      |> String.downcase()
      |> String.to_existing_atom()
    rescue
      # Never mint a new atom from a model-supplied label.
      ArgumentError -> :unknown
    end
  else
    def extract(_text, _options \\ []) do
      raise """
      Text.NER.extract/2 requires the :bumblebee dependency to load
      the default model #{@default_model}.

      Add to your mix.exs:

          {:bumblebee, "~> 0.8"},
          {:exla, "~> 1.0"}

      Then run `mix deps.get`.
      """
    end
  end
end
