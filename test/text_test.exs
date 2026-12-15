defmodule TextTest do
  use ExUnit.Case
  doctest Text
  doctest Text.Inflect.En

  describe "pluralize_noun/2 with invalid input" do
    test "a word that is not a valid UTF-8 string pluralizes to an empty string" do
      for word <- [nil, 1, :x, %{}, ~c"cat", <<0xFF, 0xFE>>] do
        assert Text.pluralize_noun(word) == ""
      end
    end

    test "invalid options are ignored and the default mode applies" do
      for options <- [nil, "x", [1, 2], [mode: :bogus], %{}] do
        assert Text.pluralize_noun("genius", options) == "geniuses"
      end

      assert Text.pluralize_noun("genius", %{mode: :classical}) == "genii"
    end
  end
end
