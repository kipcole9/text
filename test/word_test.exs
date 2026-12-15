defmodule Text.WordTest do
  use ExUnit.Case, async: true

  alias Text.Word

  describe "word_count/2" do
    test "counts whitespace-separated words" do
      assert Enum.sort(Word.word_count("the cat the dog")) ==
               [{"cat", 1}, {"dog", 1}, {"the", 2}]
    end

    test "text that is not a valid UTF-8 string has no words" do
      for text <- [nil, 1, :x, %{}, {:a}, <<0xFF, 0xFE>>] do
        assert Word.word_count(text) == []
      end
    end

    test "list elements that are not valid UTF-8 strings are not counted" do
      assert Enum.sort(Word.word_count(["a b", nil, <<0xFF>>, 3, "b"])) == [{"a", 1}, {"b", 2}]
    end

    test "a splitter that is not an arity-1 function is replaced by the default" do
      for splitter <- [nil, :x, &String.split/2] do
        assert Enum.sort(Word.word_count("a a b", splitter)) == [{"a", 2}, {"b", 1}]
      end
    end

    test "tokens the splitter returns that are not valid UTF-8 strings are not counted" do
      assert Word.word_count("a b", fn _text -> :not_a_list end) == []
      assert Word.word_count("a b", fn text -> [text, nil, <<0xFF>>] end) == [{"a b", 1}]
    end
  end

  describe "total_word_count/1, average_word_length/1 and sort/2" do
    @list [{"ab", 2}, :x, {nil, 1}, {"c", -1}, {<<0xFF>>, 1}, {"d", 1}]

    test "count only well-formed entries" do
      assert Word.total_word_count(@list) == 3
      assert Word.average_word_length(@list) == 5 / 3
    end

    test "sort only well-formed entries" do
      assert Word.sort(@list) == [{"ab", 2}, {"d", 1}]
      assert Word.sort(@list, :asc) == [{"d", 1}, {"ab", 2}]
      assert Word.sort(@list, :bogus) == [{"ab", 2}, {"d", 1}]
    end

    test "an empty or non-list frequency list has no words" do
      for list <- [[], nil, %{}, "x"] do
        assert Word.total_word_count(list) == 0
        assert Word.average_word_length(list) == 0.0
        assert Word.sort(list) == []
      end
    end
  end
end
