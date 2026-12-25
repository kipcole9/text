defmodule Text.WordFreqTest do
  use ExUnit.Case, async: false
  doctest Text.WordFreq

  alias Text.WordFreq

  test "count/2 returns positive for common words and 0 for unknown" do
    assert WordFreq.count("the") > 1_000_000
    assert WordFreq.count("zzzznotaword") == 0
  end

  test "count/2 is case insensitive" do
    assert WordFreq.count("The") == WordFreq.count("the")
    assert WordFreq.count("THE") == WordFreq.count("the")
  end

  test "frequency/2 is normalised" do
    f = WordFreq.frequency("the")
    assert f > 0.0 and f < 1.0
  end

  test "zipf/2 — common words score high, unknown is 0" do
    assert WordFreq.zipf("the") > 6.0
    assert WordFreq.zipf("zzzznotaword") == 0.0
  end

  test "rank/2 — 'you' is most frequent in the subtitle corpus" do
    assert WordFreq.rank("you") == 1
    assert is_nil(WordFreq.rank("zzzznotaword"))
  end

  test "top/2 returns descending order" do
    top10 = WordFreq.top(10)
    assert length(top10) == 10
    counts = Enum.map(top10, fn {_, c} -> c end)
    assert counts == Enum.sort(counts, :desc)
  end

  test "vocabulary_size/1 reflects bundled corpus" do
    assert WordFreq.vocabulary_size() == 30_000
  end

  test "a language with no table is an empty table" do
    language = "unloaded-#{System.unique_integer([:positive])}"

    assert WordFreq.count("hello", language: language) == 0
    assert WordFreq.frequency("hello", language: language) == 0.0
    assert WordFreq.zipf("hello", language: language) == 0.0
    assert is_nil(WordFreq.rank("hello", language: language))
    assert WordFreq.top(5, language: language) == []
    assert WordFreq.vocabulary_size(language: language) == 0
  end

  test "load_language/1 returns the helpful error for a language with no table" do
    language = "unloaded-#{System.unique_integer([:positive])}"

    assert {:error, %ArgumentError{message: message}} = WordFreq.load_language(language)
    assert message =~ "could not locate"
  end

  test "language input accepts atom, string, and BCP-47" do
    assert WordFreq.count("the", language: :en) == WordFreq.count("the", language: "en")
    assert WordFreq.count("the", language: "en-US") == WordFreq.count("the", language: :en)
  end

  describe "bundled language packs" do
    test "de, fr, es, it, nl, pt all load with zero I/O" do
      Application.delete_env(:text, :auto_download_wordfreq_data)

      for lang <- [:de, :fr, :es, :it, :nl, :pt] do
        assert WordFreq.vocabulary_size(language: lang) == 30_000

        [{first_word, first_count} | _] = WordFreq.top(1, language: lang)
        assert is_binary(first_word)
        assert first_count > 0
        assert WordFreq.rank(first_word, language: lang) == 1
      end
    end

    test "Zipf scale is sensible across languages" do
      for lang <- [:de, :fr, :es, :it, :nl, :pt] do
        [{top, _} | _] = WordFreq.top(1, language: lang)
        zipf = WordFreq.zipf(top, language: lang)
        assert zipf > 5.0, "expected #{lang} top word #{top} to have zipf > 5.0, got #{zipf}"
      end
    end
  end

  describe "invalid input" do
    test "a word that is not a valid UTF-8 string is unknown" do
      for word <- [nil, 1, :x, %{}, ~c"the", [], <<0xFF, 0xFE>>] do
        assert WordFreq.count(word) == 0
        assert WordFreq.frequency(word) == 0.0
        assert WordFreq.zipf(word) == 0.0
        assert is_nil(WordFreq.rank(word))
      end
    end

    test "top/2 with an n that is not a positive integer is empty" do
      for n <- [0, -1, 1.5, nil, "5"] do
        assert WordFreq.top(n) == []
      end
    end

    test "invalid options take the default language" do
      for options <- [nil, "x", 1, [1, 2], [language: %{}], [language: nil], [language: 1]] do
        assert WordFreq.count("the", options) == WordFreq.count("the")
        assert WordFreq.vocabulary_size(options) == WordFreq.vocabulary_size()
      end
    end

    test "load_language/2 returns an error for a path it cannot read" do
      assert {:error, %File.Error{reason: :enoent}} =
               WordFreq.load_language(:xx_test, "/definitely/not/a/path.tsv")

      assert {:error, %ArgumentError{}} = WordFreq.load_language(:xx_test, nil)
    end

    @tag :tmp_dir
    test "load_language/2 skips lines that are not a valid word and count", %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "table.tsv")
      File.write!(path, "good\t10\n" <> <<0xFF>> <> "\t5\nnocount\nbad\tx\nneg\t-3\n")

      assert WordFreq.load_language(:xx_skip_test, path) == :ok
      assert WordFreq.vocabulary_size(language: :xx_skip_test) == 1
      assert WordFreq.count("good", language: :xx_skip_test) == 10
    end
  end
end
