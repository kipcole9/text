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
        other = %{entity | phrase: "?", label: "NO-SUCH-LABEL-ANYWHERE"}
        {:ok, serving: Text.StubServing.new(fn _text -> %{entities: [entity, other]} end)}
      end

      test "runs a named serving process", %{serving: serving} do
        start_supervised!({Nx.Serving, serving: serving, name: __MODULE__.Serving})

        assert POS.tag("cat ?", serving: __MODULE__.Serving) ==
                 [{"cat", :noun, 0.9}, {"?", :unknown, 0.9}]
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
