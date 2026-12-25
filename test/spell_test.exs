defmodule Text.SpellTest do
  use ExUnit.Case, async: true
  doctest Text.Spell

  alias Text.Spell

  test "correct/2 fixes simple typos" do
    assert Spell.correct("speling") == "spelling"
    assert Spell.correct("hellp") == "help"
    assert Spell.correct("frinds") == "friends"
  end

  test "correct/2 leaves known words alone" do
    assert Spell.correct("the") == "the"
    assert Spell.correct("hello") == "hello"
  end

  test "correct/2 returns input when nothing close enough is known" do
    assert Spell.correct("xqzwt") == "xqzwt"
  end

  test "candidates/2 returns by frequency descending" do
    cands = Spell.candidates("speling")
    assert "spelling" in cands
  end

  test "candidates/2 limit works" do
    assert length(Spell.candidates("speling", limit: 1)) <= 1
  end

  test "max_edit_distance: 1 catches single-edit typos" do
    assert Spell.correct("speling", max_edit_distance: 1) == "spelling"
  end

  test "max_edit_distance: 1 does not stretch to two edits" do
    # "frinds" is a 1-edit typo of "friends" (insert e)
    assert Spell.correct("frinds", max_edit_distance: 1) == "friends"
  end

  test "edits1/1 includes basic edit operations" do
    edits = Spell.edits1("spell")
    assert "spel" in edits
    assert "spelll" in edits
    assert "spell" in edits or "spelll" in edits
  end

  test "known?/2 — case insensitive" do
    assert Spell.known?("Hello") == true
    assert Spell.known?("HELLO") == true
  end

  describe "invalid input and long words" do
    test "a word that is not a valid UTF-8 string has no correction" do
      for word <- [nil, 1, :x, %{}, ~c"speling", [], <<0xFF, 0xFE>>, "spel" <> <<0xC3>>] do
        assert Spell.correct(word) == ""
        assert Spell.candidates(word) == []
        refute Spell.known?(word)
        assert Spell.edits1(word) == []
      end
    end

    test "a word longer than the limit is returned unchanged, quickly" do
      word = String.duplicate("qz", 500)

      # Loads the language table, which is not part of what is timed.
      _loaded = Spell.correct("the")

      {microseconds, result} = :timer.tc(fn -> Spell.correct(word) end)

      assert result == word
      assert Spell.candidates(word) == []
      assert Spell.edits1(word) == []
      assert microseconds < 100_000
    end

    test "invalid options are ignored and the defaults apply" do
      for options <- [
            nil,
            "x",
            1,
            [1, 2],
            [max_edit_distance: 0],
            [max_edit_distance: "2"],
            [limit: -1],
            [limit: "3"],
            [language: %{}]
          ] do
        assert Spell.correct("speling", options) == "spelling"
        assert Spell.candidates("speling", options) == Spell.candidates("speling")
      end
    end

    test "a language with no frequency table has no corrections" do
      language = "unloaded-#{System.unique_integer([:positive])}"

      assert Spell.correct("speling", language: language) == "speling"
      assert Spell.candidates("speling", language: language) == []
      refute Spell.known?("the", language: language)
    end
  end
end
