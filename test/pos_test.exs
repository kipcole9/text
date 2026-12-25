defmodule Text.POSTest do
  use ExUnit.Case, async: false

  alias Text.POS

  describe "without :bumblebee compiled, the module raises a helpful message" do
    @describetag skip: Code.ensure_loaded?(Bumblebee)

    test "tag/2 raises ArgumentError-like message" do
      assert_raise RuntimeError, ~r/:bumblebee/, fn ->
        POS.tag("hello world")
      end
    end
  end

  if Code.ensure_loaded?(Bumblebee) do
    describe "tag/2 with a stub serving" do
      setup do
        entity = %{phrase: "cat", label: "NNP", start: 0, end: 3, score: 0.9}
        other = %{entity | phrase: "?", label: "NO-SUCH-LABEL-ANYWHERE", start: 4, end: 5}
        {:ok, serving: Text.StubServing.new(fn _text -> %{entities: [entity, other]} end)}
      end

      test "runs a named serving process", %{serving: serving} do
        start_supervised!({Nx.Serving, serving: serving, name: __MODULE__.Serving})

        assert POS.tag("cat ?", serving: __MODULE__.Serving) ==
                 [{"cat", :noun, 0.9}, {"?", :unknown, 0.9}]
      end

      test "a group of words with the same label is split, in the case of the text" do
        entity = %{phrase: "zoë dent", label: "PROPN", start: 0, end: 9, score: 0.9}
        serving = Text.StubServing.new(fn _text -> %{entities: [entity]} end)

        assert POS.tag("Zoë Dent", serving: serving) == [
                 {"Zoë", :noun, 0.9},
                 {"Dent", :noun, 0.9}
               ]
      end

      test "the phrase is used when there are no usable offsets" do
        for {first, last} <- [{nil, nil}, {0, 99}, {3, 3}, {2, 3}] do
          entity = %{phrase: "zoë", label: "NOUN", start: first, end: last, score: 0.9}
          serving = Text.StubServing.new(fn _text -> %{entities: [entity]} end)

          assert POS.tag("Zoë", serving: serving) == [{"zoë", :noun, 0.9}]
        end
      end

      test "Universal Dependencies and Penn Treebank labels have the same tags" do
        labels = %{
          noun: ~w[NOUN PROPN NN NNS NNP NNPS],
          verb: ~w[VERB VB VBD VBG VBN VBP VBZ],
          aux: ~w[AUX],
          modal: ~w[MD],
          adj: ~w[ADJ JJ JJR JJS],
          adv: ~w[ADV RB RBR RBS WRB],
          pron: ~w[PRON PRP PRP$ WP WP$ EX],
          det: ~w[DET DT PDT WDT],
          prep: ~w[ADP IN TO],
          conj: ~w[CCONJ SCONJ CC],
          num: ~w[NUM CD],
          part: ~w[PART RP POS],
          interj: ~w[INTJ UH],
          sym: ~w[SYM],
          punct: ["PUNCT", ".", ",", ":", "(", ")"],
          unknown: ~w[X]
        }

        for {tag, names} <- labels, label <- names do
          entity = %{phrase: "x", label: label, start: 0, end: 1, score: 0.9}
          serving = Text.StubServing.new(fn _text -> %{entities: [entity]} end)

          assert {label, POS.tag("x", serving: serving)} == {label, [{"x", tag, 0.9}]}
        end
      end

      test "text that is not a valid UTF-8 string has no tags", %{serving: serving} do
        for text <- [nil, 1, :x, %{}, ~c"text", [], <<0xFF, 0xFE>>] do
          assert POS.tag(text, serving: serving) == []
        end
      end

      test "entries that are not options are ignored", %{serving: serving} do
        assert [{"cat", :noun, _score} | _] = POS.tag("cat", [1, {"x", 2}, {:serving, serving}])
      end

      @tag :tmp_dir
      @tag :capture_log
      test "there are no tags when the model cannot be loaded", %{tmp_dir: dir} do
        Text.StubServing.without_models(dir, fn ->
          assert POS.tag("cat", model: "no-such/model") == []
        end)
      end
    end
  end

  describe "tag/2 against the real model" do
    @describetag :requires_bumblebee_model

    setup do
      POS.reset(:all)
      :ok
    end

    test "tags an English sentence" do
      results = POS.tag("The cat sat on the mat.")

      assert is_list(results)
      assert results != []

      Enum.each(results, fn {token, tag, score} ->
        assert is_binary(token)
        assert is_atom(tag)
        assert is_float(score)
      end)
    end

    test "identifies nouns and verbs in a simple sentence" do
      results = POS.tag("Cats jump quickly")
      tags = Enum.map(results, fn {_t, tag, _s} -> tag end)
      assert :noun in tags
      assert :verb in tags
    end
  end
end
