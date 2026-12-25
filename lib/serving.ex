defmodule Text.Serving do
  @moduledoc false

  # Runs text through an `Nx.Serving` for the Bumblebee-backed modules
  # (`Text.POS`, `Text.NER`, `Text.Sentiment.Backends.Bumblebee` and
  # `Text.WordCloud.Backends.KeyBERT`): the caller's own serving when
  # `:serving` is given, otherwise one built for `:model` and kept in
  # `Text.Cache`.
  #
  # Nothing here raises. Bumblebee returns an error for a model it
  # cannot download but raises for one it does not support, and
  # `Nx.Serving` raises or exits, so both are called behind one rescue.
  # A failure is logged as a warning, without the text being analysed,
  # and returned as `:error` for the caller to turn into its own empty
  # result.

  require Logger

  # Optional dependencies. These functions are only called by modules
  # that checked at compile time that Bumblebee is there.
  @compile {:no_warn_undefined, [Bumblebee, EXLA, Nx.Serving]}

  @typedoc """
  What a calling module needs from its serving: `:result` is the key of
  the serving's output to return, `:tokenizers` maps a model to the
  repository its tokenizer is in when that is not the model's own, and
  `:build` makes the serving from the loaded model and tokenizer.

  """
  @type config :: %{
          owner: module(),
          model: String.t(),
          tokenizers: %{String.t() => String.t()},
          compile: keyword(),
          result: atom(),
          build: (map(), struct(), keyword() -> struct())
        }

  @doc false
  @spec run(String.t(), keyword(), config()) :: {:ok, term()} | :error
  def run(text, options, config) do
    case run_all([text], options, config) do
      {:ok, [result]} -> {:ok, result}
      :error -> :error
    end
  end

  @doc false
  @spec run_all([String.t()], keyword(), config()) :: {:ok, [term()]} | :error
  def run_all(texts, options, config) do
    case guarded(fn -> run_texts(texts, options, config) end) do
      {:ok, results} ->
        {:ok, results}

      {:error, reason} ->
        Logger.warning("#{inspect(config.owner)} returned no result: #{reason}")
        :error
    end
  end

  # The `:model` option, or the default when it is not a usable name.
  @doc false
  @spec model(keyword(), config()) :: String.t()
  def model(options, config) do
    Text.Options.get(options, :model, config.model, &repository?/1)
  end

  # Drops the cached serving of `model`, or all those of `owner`.
  @doc false
  @spec reset(module(), term()) :: :ok
  def reset(owner, :all) do
    Text.Cache.delete_tagged({owner, :serving})
  end

  def reset(owner, model) when is_binary(model) do
    Text.Cache.delete({{owner, :serving}, model})
  end

  def reset(_owner, _model) do
    :ok
  end

  defp run_texts(texts, options, config) do
    with {:ok, serving} <- serving(options, config) do
      collect(texts, serving, config.result, [])
    end
  end

  defp collect([], _serving, _key, results) do
    {:ok, Enum.reverse(results)}
  end

  defp collect([text | rest], serving, key, results) do
    case predict(serving, text) do
      %{^key => result} -> collect(rest, serving, key, [result | results])
      _other -> {:error, "the serving's output has no #{inspect(key)}, so it is for another task"}
    end
  end

  # `run/2` takes a serving struct and runs it in this process;
  # `batched_run/2` takes the name of a serving process.
  defp predict(serving, text) when is_struct(serving) do
    Nx.Serving.run(serving, text)
  end

  defp predict(name, text) do
    Nx.Serving.batched_run(name, text)
  end

  defp serving(options, config) do
    serving = Keyword.get(options, :serving)

    cond do
      is_nil(serving) ->
        options
        |> model(config)
        |> cached_serving(options, config)

      serving?(serving) ->
        {:ok, serving}

      true ->
        {:error, "the :serving option is neither an Nx.Serving nor the name of one"}
    end
  end

  defp serving?({scope, name}) when scope in [:local, :distributed] do
    is_atom(name) and not is_nil(name)
  end

  defp serving?(serving) do
    is_struct(serving, Nx.Serving) or is_atom(serving)
  end

  defp cached_serving(model, options, config) do
    cache_key = {{config.owner, :serving}, model}

    with :error <- Text.Cache.fetch(cache_key),
         {:ok, serving} <- build_serving(model, options, config) do
      Text.Cache.put(cache_key, serving)
      {:ok, serving}
    end
  end

  defp build_serving(model, options, config) do
    tokenizer_default = Map.get(config.tokenizers, model, model)
    tokenizer = Text.Options.get(options, :tokenizer_repo, tokenizer_default, &repository?/1)
    compile = Text.Options.get(options, :compile, config.compile, &compile?/1)
    defn_options = Text.Options.get(options, :defn_options, defn_options(), &Keyword.keyword?/1)

    with {:ok, model_info} <- Bumblebee.load_model({:hf, model}),
         {:ok, tokenizer} <- Bumblebee.load_tokenizer({:hf, tokenizer}) do
      {:ok, config.build.(model_info, tokenizer, compile: compile, defn_options: defn_options)}
    end
  end

  defp defn_options do
    if Code.ensure_loaded?(EXLA) do
      [compiler: EXLA]
    else
      []
    end
  end

  defp repository?(name) do
    Text.Options.string?(name) and name != ""
  end

  # Bumblebee needs both keys and accepts no others. A sequence length
  # may be a list, one compiled graph for each.
  defp compile?(compile) do
    Keyword.keyword?(compile) and
      Enum.sort(Keyword.keys(compile)) == [:batch_size, :sequence_length] and
      positive?(compile[:batch_size]) and
      sequence_length?(compile[:sequence_length])
  end

  defp sequence_length?([_ | _] = lengths) do
    not List.improper?(lengths) and Enum.all?(lengths, &positive?/1)
  end

  defp sequence_length?(length) do
    positive?(length)
  end

  defp positive?(value) do
    is_integer(value) and value > 0
  end

  defp guarded(fun) do
    fun.()
  rescue
    exception -> {:error, Exception.message(exception)}
  catch
    :exit, reason -> {:error, exit_message(reason)}
  end

  # An exit from a call carries the call's arguments, one of which is
  # the text, so only the reason itself is reported.
  defp exit_message({reason, {module, function, arguments}})
       when is_atom(module) and is_atom(function) and is_list(arguments) do
    exit_message(reason)
  end

  defp exit_message({exception, _stacktrace}) when is_exception(exception) do
    Exception.message(exception)
  end

  defp exit_message(reason) when is_atom(reason) do
    "the serving process exited with #{inspect(reason)}"
  end

  defp exit_message(_reason) do
    "the serving process exited"
  end
end
