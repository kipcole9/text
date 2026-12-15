defmodule Text.Inflect.EnTest do
  use ExUnit.Case, async: true

  alias Text.Inflect.En

  describe "invalid input" do
    test "every entry point returns an empty string for a word that is not a string" do
      for word <- [nil, 1, :cat, ~c"cat", %{}, {:a}, [], <<0xFF, 0xFE>>] do
        assert En.pluralize(word) == ""
        assert En.singularize(word) == ""
        assert En.pluralize_noun(word) == ""
        assert En.singularize_noun(word) == ""
        assert En.pluralize_verb(word) == ""
        assert En.pluralize_adjective(word) == ""
      end
    end

    test "a mode other than :classical is treated as :modern" do
      for mode <- [nil, 1, "classical", :latin, %{}] do
        assert En.pluralize("cactus", mode) == En.pluralize("cactus", :modern)
        assert En.singularize("cacti", mode) == En.singularize("cacti", :modern)
        assert En.pluralize_noun("formula", mode) == En.pluralize_noun("formula", :modern)
        assert En.singularize_noun("formulae", mode) == En.singularize_noun("formulae", :modern)
      end
    end
  end
end
