if Code.ensure_loaded?(Nx.Serving) do
  defmodule Text.StubServing do
    @moduledoc false

    # Servings that answer without a model, for the Bumblebee-backed
    # modules. `answer` is given the text and returns the output.
    def new(answer) when is_function(answer, 1) do
      fn options -> Nx.Defn.jit(&Function.identity/1, options) end
      |> Nx.Serving.new()
      |> Nx.Serving.client_preprocessing(fn text -> {Nx.Batch.stack([Nx.tensor(0)]), text} end)
      |> Nx.Serving.client_postprocessing(fn _output, text -> answer.(text) end)
    end

    # Runs `function` with Bumblebee offline and an empty model cache,
    # so that no model can be loaded.
    def without_models(cache_dir, function) do
      previous = Map.new(["BUMBLEBEE_OFFLINE", "BUMBLEBEE_CACHE_DIR"], &{&1, System.get_env(&1)})
      System.put_env(%{"BUMBLEBEE_OFFLINE" => "true", "BUMBLEBEE_CACHE_DIR" => cache_dir})

      try do
        function.()
      after
        System.put_env(previous)
      end
    end
  end
end
