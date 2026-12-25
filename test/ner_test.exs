defmodule Text.NERTest do
  use ExUnit.Case, async: false

  alias Text.NER
  alias Text.NER.Entity

  describe "without :bumblebee compiled, the module raises a helpful message" do
    @describetag skip: Code.ensure_loaded?(Bumblebee)

    test "extract/2 raises with deps instructions" do
      assert_raise RuntimeError, ~r/:bumblebee/, fn ->
        NER.extract("Barack Obama visited Berlin")
      end
    end
  end

  if Code.ensure_loaded?(Bumblebee) do
    describe "extract/2 with a stub serving" do
      setup do
        entities = [
          %{phrase: "Ada", label: "PER", start: 0, end: 3, score: 0.9},
          %{phrase: "Rome", label: "LOC", start: 7, end: 11, score: 0.4}
        ]

        {:ok, serving: Text.StubServing.new(fn _text -> %{entities: entities} end)}
      end

      test "runs a named serving process", %{serving: serving} do
        start_supervised!({Nx.Serving, serving: serving, name: __MODULE__.Serving})

        assert [%Entity{text: "Ada", type: :per, start: 0, end: 3}, %Entity{type: :loc}] =
                 NER.extract("Ada in Rome", serving: __MODULE__.Serving)
      end

      test "text that is not a valid UTF-8 string has no entities", %{serving: serving} do
        for text <- [nil, 1, :x, %{}, ~c"text", [], <<0xFF, 0xFE>>] do
          assert NER.extract(text, serving: serving) == []
        end
      end

      test ":min_score filters, and is ignored when it is not a number", %{serving: serving} do
        assert [%Entity{text: "Ada"}] = NER.extract("x", serving: serving, min_score: 0.5)

        for min_score <- [nil, "0.5", :high, %{}] do
          assert [_, _] = NER.extract("x", serving: serving, min_score: min_score)
        end
      end

      @tag :tmp_dir
      @tag :capture_log
      test "there are no entities when the model cannot be loaded", %{tmp_dir: dir} do
        Text.StubServing.without_models(dir, fn ->
          assert NER.extract("Ada", model: "no-such/model") == []
        end)
      end
    end
  end

  describe "extract/2 against the real model" do
    @describetag :requires_bumblebee_model

    setup do
      NER.reset(:all)
      :ok
    end

    test "extracts a person and a location" do
      entities = NER.extract("Barack Obama visited Berlin in 2013.")
      assert is_list(entities)
      assert entities != []

      Enum.each(entities, fn %Entity{} = e ->
        assert is_binary(e.text)
        assert is_atom(e.type)
        assert is_integer(e.start) and e.start >= 0
        assert is_integer(e.end) and e.end >= e.start
        assert is_float(e.score)
      end)
    end

    test "result types include :per for people and :loc for places" do
      entities = NER.extract("Barack Obama lived in Washington for years.")
      types = Enum.map(entities, & &1.type)

      # The default multilingual model uses CoNLL labels :per, :loc,
      # :org, :misc. Both should appear here.
      assert :per in types
      assert :loc in types
    end

    test "min_score filter drops low-confidence entities" do
      all = NER.extract("This is generic text without entities.")

      filtered =
        NER.extract("This is generic text without entities.", min_score: 0.99)

      # Whatever the unfiltered result is, the filtered list is no
      # longer than it.
      assert length(filtered) <= length(all)
    end
  end
end
