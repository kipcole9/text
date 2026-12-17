defmodule Text.EmojiTest do
  use ExUnit.Case, async: false
  doctest Text.Emoji

  alias Text.Emoji

  test "extract/1" do
    assert Emoji.extract("a 😀 b 🎉") == ["😀", "🎉"]
    assert Emoji.extract("none") == []
  end

  test "count/1" do
    assert Emoji.count("a 😀 b 🎉") == 2
    assert Emoji.count("none") == 0
  end

  test "contains?/1" do
    assert Emoji.contains?("hi 😀") == true
    assert Emoji.contains?("hi") == false
  end

  test "strip/1" do
    assert Emoji.strip("a 😀 b") == "a  b"
  end

  test "demojize/2 — known emoji" do
    assert Emoji.demojize("hi 😀") == "hi :grinning_face:"
    assert Emoji.demojize("hearts ❤") == "hearts :red_heart:"
  end

  test "demojize/2 — unknown emoji round-trips as itself" do
    assert Emoji.demojize("rare 🪿") == "rare 🪿"
  end

  test "demojize/2 custom delimiter" do
    assert Emoji.demojize("hi 😀", delimiter: "|") == "hi |grinning_face|"
  end

  test "emojize/2" do
    assert Emoji.emojize("hi :grinning_face:") == "hi 😀"
    assert Emoji.emojize("unknown :nonexistent_xyz:") == "unknown :nonexistent_xyz:"
  end

  test "demojize → emojize round-trip on known emoji" do
    text = "I love 🐈 and 🔥 and 💯"

    assert text
           |> Emoji.demojize()
           |> Emoji.emojize() == text
  end

  test "add_emoji/1 extends the lookup" do
    assert Emoji.demojize("custom 🦋") == "custom 🦋"
    Emoji.add_emoji(%{"🦋" => "butterfly"})
    assert Emoji.demojize("custom 🦋") == "custom :butterfly:"
    assert Emoji.emojize("see :butterfly:") == "see 🦋"
  end

  describe "sentiment/1" do
    test "returns the full record for a known emoji" do
      record = Emoji.sentiment("😂")
      assert record.emoji == "😂"
      assert record.occurrences > 0
      assert record.score > 0.0
      assert record.score <= 1.0
      assert record.negative + record.neutral + record.positive == record.occurrences
    end

    test "returns nil for unknown emoji" do
      assert is_nil(Emoji.sentiment("not_an_emoji_string"))
    end

    test "negative emoji yields a negative score" do
      assert %{score: s} = Emoji.sentiment("😩")
      assert s < 0.0
    end
  end

  describe "text_sentiment/1" do
    test "returns nil when the text has no scoreable emoji" do
      assert is_nil(Emoji.text_sentiment("hello world"))
    end

    test "averages scores across the emoji in the text" do
      assert {score, count} = Emoji.text_sentiment("yay 😂❤")
      assert count == 2
      assert score > 0.0
    end

    test "skips unknown emoji" do
      # Mix one known + one rare emoji; only the known one contributes
      assert {_score, 1} = Emoji.text_sentiment("😂🪿")
    end
  end

  describe "invalid input" do
    @invalid_text [nil, 1, 1.5, :x, %{}, {:a}, ~c"abc", [], <<0xFF, 0xFE>>, "abc" <> <<0xC3>>]

    test "text that is not a valid UTF-8 string has no emoji" do
      for text <- @invalid_text do
        assert Emoji.extract(text) == []
        assert Emoji.count(text) == 0
        refute Emoji.contains?(text)
        assert Emoji.strip(text) == ""
        assert Emoji.demojize(text) == ""
        assert Emoji.emojize(text) == ""
        assert is_nil(Emoji.sentiment(text))
        assert is_nil(Emoji.text_sentiment(text))
      end
    end

    test "an invalid or empty :delimiter takes the default" do
      for options <- [nil, "x", 1, [1, 2], [delimiter: ""], [delimiter: 1], [delimiter: <<0xFF>>]] do
        assert Emoji.demojize("hi 😀", options) == "hi :grinning_face:"
        assert Emoji.emojize("hi :grinning_face:", options) == "hi 😀"
      end
    end

    test "a :delimiter with regex metacharacters is matched as written" do
      assert Emoji.emojize("(grinning_face( |grinning_face|", delimiter: "(") ==
               "😀 |grinning_face|"
    end

    test "add_emoji/1 ignores invalid entries and anything but a map or list" do
      for entries <- [nil, 1, "x", [1, {:a}]] do
        assert Emoji.add_emoji(entries) == :ok
      end

      assert Emoji.add_emoji(%{nil => "x", "🫚" => :ginger_test, <<0xFF>> => "y"}) == :ok
      assert Emoji.add_emoji([{"🫛", "pea_test"}, :x | :improper]) == :ok

      assert Emoji.demojize("a 🫚 b 🫛") == "a :ginger_test: b :pea_test:"
      assert Emoji.emojize(":ginger_test: :pea_test:") == "🫚 🫛"
    end
  end
end
