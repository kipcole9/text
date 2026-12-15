defmodule Text.TruecaseTest do
  use ExUnit.Case, async: false
  doctest Text.Truecase

  alias Text.Truecase

  test "capitalizes sentence starts" do
    assert Truecase.truecase("hello world.") == "Hello world."
    assert Truecase.truecase("hello. world.") == "Hello. World."
  end

  test "applies lexicon to proper nouns" do
    assert Truecase.truecase("london is in england.") == "London is in England."
  end

  test "applies lexicon to acronyms" do
    assert Truecase.truecase("call the fbi.") == "Call the FBI."
  end

  test "applies lexicon to brand names" do
    assert Truecase.truecase("buy an iphone from apple.") == "Buy an iPhone from Apple."
  end

  test "leaves unknown words alone" do
    assert Truecase.truecase("foo bar baz.") == "Foo bar baz."
  end

  test "capitalize_sentences: false skips sentence-start handling" do
    assert Truecase.truecase("hello london.", capitalize_sentences: false) == "hello London."
  end

  test "add_terms/1 extends the lexicon" do
    assert Truecase.truecase("the widgetx api was launched.") ==
             "The widgetx API was launched."

    Truecase.add_terms(%{"widgetx" => "WidgetX"})

    assert Truecase.truecase("the widgetx api was launched.") ==
             "The WidgetX API was launched."
  end

  describe "invalid input" do
    test "text that is not a valid UTF-8 string truecases to an empty string" do
      for text <- [nil, 1, :x, %{}, ~c"abc", [], <<0xFF, 0xFE>>] do
        assert Truecase.truecase(text) == ""
      end
    end

    test "invalid options are ignored and the defaults apply" do
      for options <- [nil, "x", [1, 2], [capitalize_sentences: "x"]] do
        assert Truecase.truecase("hello. bye.", options) == "Hello. Bye."
      end
    end

    test "add_terms/1 ignores invalid entries and anything but a map or list" do
      for terms <- [nil, 1, "x", [1, {:a}]] do
        assert Truecase.add_terms(terms) == :ok
      end

      terms = %{
        nil => "X",
        "zorkx" => 1,
        <<0xFF>> => "Y",
        "qwertyx" => "QwertyX",
        gizmox: :GizmoX
      }

      assert Truecase.add_terms(terms) == :ok
      assert Truecase.add_terms([{"blargx", "BlargX"}, :x | :improper]) == :ok

      assert Truecase.truecase("qwertyx blargx gizmox zorkx nil", capitalize_sentences: false) ==
               "QwertyX BlargX GizmoX zorkx nil"
    end
  end
end
