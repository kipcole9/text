defmodule Text.Sentiment.Backends.BumblebeeTest do
  # Async would race on the serving cache in Text.Cache. Sync to keep
  # backend reset between tests deterministic.
  use ExUnit.Case, async: false

  if Code.ensure_loaded?(Bumblebee) do
    doctest Text.Sentiment.Backends.Bumblebee
  end

  alias Text.Sentiment

  describe "Backend.resolve/1 — routing" do
    test "default is Lexicon when no option / config" do
      Application.delete_env(:text, :sentiment_backend)
      assert Sentiment.Backend.resolve([]) == Sentiment.Backends.Lexicon
    end

    test ":backend option overrides default" do
      assert Sentiment.Backend.resolve(backend: Sentiment.Backends.Bumblebee) ==
               Sentiment.Backends.Bumblebee
    end

    test "application config overrides default but loses to :backend option" do
      Application.put_env(:text, :sentiment_backend, Sentiment.Backends.Bumblebee)

      try do
        assert Sentiment.Backend.resolve([]) == Sentiment.Backends.Bumblebee

        assert Sentiment.Backend.resolve(backend: Sentiment.Backends.Lexicon) ==
                 Sentiment.Backends.Lexicon
      after
        Application.delete_env(:text, :sentiment_backend)
      end
    end
  end

  if Code.ensure_loaded?(Bumblebee) do
    describe "Backends.Bumblebee.analyze/2 with a stub serving" do
      setup do
        predictions = [%{label: "positive", score: 0.7}, %{label: "negative", score: 0.1}]
        {:ok, serving: Text.StubServing.new(fn _text -> %{predictions: predictions} end)}
      end

      test "runs a named serving process", %{serving: serving} do
        start_supervised!({Nx.Serving, serving: serving, name: __MODULE__.Serving})
        options = [backend: Sentiment.Backends.Bumblebee, serving: __MODULE__.Serving]

        assert %{label: :positive, scores: %{positive: 0.7, negative: 0.1}} =
                 Sentiment.analyze("good", options)
      end

      test "text that is not a valid UTF-8 string is neutral", %{serving: serving} do
        for text <- [nil, 1, :x, %{}, ~c"text", [], <<0xFF, 0xFE>>] do
          result = Sentiment.Backends.Bumblebee.analyze(text, serving: serving)
          assert result.label == :neutral
          assert result.compound == 0.0
          assert result.scores == %{positive: 0.0, neutral: 0.0, negative: 0.0}
        end
      end

      test "thresholds that are not numbers take the default", %{serving: serving} do
        for value <- [nil, "1", :x] do
          options = [serving: serving, positive_threshold: value, negative_threshold: value]
          assert Sentiment.Backends.Bumblebee.analyze("good", options).label == :positive
        end
      end

      @tag :tmp_dir
      @tag :capture_log
      test "the result is neutral when the model cannot be loaded", %{tmp_dir: dir} do
        Text.StubServing.without_models(dir, fn ->
          result = Sentiment.Backends.Bumblebee.analyze("good", model: "no-such/model")
          assert result.label == :neutral
          assert result.model == "no-such/model"
        end)
      end
    end
  end

  describe "Backends.Bumblebee.analyze/2 — needs network + model download" do
    @describetag :requires_bumblebee_model

    setup do
      Sentiment.Backends.Bumblebee.reset(:all)
      :ok
    end

    test "returns the standard result shape" do
      result = Sentiment.Backends.Bumblebee.analyze("This is a fantastic product!")

      assert result.label in [:positive, :negative, :neutral]
      assert is_float(result.compound)
      assert result.compound >= -1.0 and result.compound <= 1.0
      assert result.backend == Sentiment.Backends.Bumblebee
      assert is_binary(result.model)
      assert is_map(result.scores)
      assert Map.has_key?(result.scores, :positive)
      assert Map.has_key?(result.scores, :negative)
    end

    test "positive English input scores positive" do
      result = Sentiment.Backends.Bumblebee.analyze("I absolutely love this!")
      assert result.label == :positive
      assert result.compound > 0
    end

    test "negative English input scores negative" do
      result = Sentiment.Backends.Bumblebee.analyze("This was a terrible, awful experience.")
      assert result.label == :negative
      assert result.compound < 0
    end

    test "multilingual: French positive" do
      result = Sentiment.Backends.Bumblebee.analyze("J'adore ce produit, c'est excellent!")
      assert result.label == :positive
    end

    test "multilingual: Spanish positive" do
      result = Sentiment.Backends.Bumblebee.analyze("¡Me encanta este lugar, es maravilloso!")
      assert result.label == :positive
    end

    test "Sentiment.analyze with explicit backend" do
      result = Sentiment.analyze("Great product!", backend: Sentiment.Backends.Bumblebee)
      assert result.backend == Sentiment.Backends.Bumblebee
      assert result.label == :positive
    end

    test "result includes the resolved language when provided" do
      {:ok, tag} = Localize.validate_locale("fr-CA")

      result =
        Sentiment.Backends.Bumblebee.analyze(
          "Ce produit est excellent",
          language: tag
        )

      assert result.language == :fr
    end
  end
end
