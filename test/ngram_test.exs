defmodule Text.NgramTest do
  use ExUnit.Case, async: true
  doctest Text.Ngram

  alias Text.Ngram

  describe "ngram/2" do
    test "counts the n-grams of each size from 2 to 7" do
      assert Ngram.ngram("abcabc", 3) == %{~c"abc" => 2, ~c"bca" => 1, ~c"cab" => 1}
      assert Ngram.ngram("abcdefg", 7) == %{~c"abcdefg" => 1}
    end

    test "is reached through Text.ngram/2" do
      assert Text.ngram("abab", 2) == Ngram.ngram("abab", 2)
    end

    test "text that is not a valid UTF-8 string has no n-grams" do
      for text <- [nil, 1, :x, %{}, ~c"abc", [], <<0xFF, 0xFE>>, "abc" <> <<0xC3>>] do
        assert Ngram.ngram(text, 2) == %{}
      end
    end

    test "a size outside 2..7 has no n-grams" do
      for n <- [0, 1, 8, -1, nil, 1.5, "2", :x] do
        assert Ngram.ngram("abcdefgh", n) == %{}
      end
    end
  end
end
