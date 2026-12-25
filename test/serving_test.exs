if Code.ensure_loaded?(Bumblebee) do
  defmodule Text.ServingTest do
    use ExUnit.Case, async: false

    import ExUnit.CaptureLog

    alias Text.{Serving, StubServing}

    @config %{
      owner: __MODULE__,
      model: "default/model",
      tokenizers: %{},
      compile: [batch_size: 1, sequence_length: 8],
      result: :answer,
      build: &__MODULE__.build/3
    }

    def build(_model_info, _tokenizer, _options) do
      StubServing.new(&%{answer: &1})
    end

    describe "run/3" do
      test "runs a serving struct and a named serving process" do
        serving = build(nil, nil, [])
        start_supervised!({Nx.Serving, serving: serving, name: __MODULE__.Named})

        for option <- [serving, __MODULE__.Named, {:local, __MODULE__.Named}] do
          assert Serving.run("hello", [serving: option], @config) == {:ok, "hello"}
        end
      end

      test "a serving that is not running, or not a serving, is a logged error" do
        for option <- [
              __MODULE__.NotRunning,
              self(),
              "name",
              1,
              %{},
              {:global, :x},
              ~D[2026-01-01]
            ] do
          log =
            capture_log(fn ->
              assert Serving.run("private words", [serving: option], @config) == :error
            end)

          assert log =~ "Text.ServingTest returned no result"
          refute log =~ "private words"
        end
      end

      test "a serving for another task is a logged error" do
        serving = StubServing.new(fn _text -> %{other: 1} end)

        log =
          capture_log(fn -> assert Serving.run("x", [serving: serving], @config) == :error end)

        assert log =~ "no :answer"
      end

      test "a serving that raises is a logged error" do
        serving = StubServing.new(fn _text -> raise ArgumentError, "cannot run" end)

        log =
          capture_log(fn -> assert Serving.run("x", [serving: serving], @config) == :error end)

        assert log =~ "cannot run"
      end

      @tag :tmp_dir
      test "a model that cannot be loaded is a logged error, and is not cached", %{tmp_dir: dir} do
        log =
          capture_log(fn ->
            StubServing.without_models(dir, fn ->
              assert Serving.run("x", [], @config) == :error
              assert Serving.run("x", [model: "a b\n"], @config) == :error
            end)
          end)

        assert log =~ "default/model"
        assert Text.Cache.fetch({{__MODULE__, :serving}, "default/model"}) == :error
      end

      test "a cached serving is used for its model until it is reset" do
        Text.Cache.put({{__MODULE__, :serving}, "default/model"}, build(nil, nil, []))
        Text.Cache.put({{__MODULE__, :serving}, "other/model"}, build(nil, nil, []))

        assert Serving.run("x", [], @config) == {:ok, "x"}
        assert Serving.run("x", [model: "other/model"], @config) == {:ok, "x"}

        assert Serving.reset(__MODULE__, "other/model") == :ok
        assert Text.Cache.fetch({{__MODULE__, :serving}, "other/model"}) == :error
        assert {:ok, _serving} = Text.Cache.fetch({{__MODULE__, :serving}, "default/model"})

        assert Serving.reset(__MODULE__, nil) == :ok
        assert Serving.reset(__MODULE__, :all) == :ok
        assert Text.Cache.fetch({{__MODULE__, :serving}, "default/model"}) == :error
      end
    end

    test "run_all/3 returns a result for each text, in order" do
      serving = build(nil, nil, [])
      assert Serving.run_all(["a", "b"], [serving: serving], @config) == {:ok, ["a", "b"]}
    end

    test "model/2 takes the default for anything that is not a name" do
      assert Serving.model([model: "a/b"], @config) == "a/b"

      for model <- [nil, :x, 1, "", <<0xFF>>, []] do
        assert Serving.model([model: model], @config) == "default/model"
      end
    end
  end
end
