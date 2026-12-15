defmodule Text.LemmaTest do
  use ExUnit.Case, async: true
  doctest Text.Lemma

  alias Text.Lemma

  test "common English inflections" do
    assert Lemma.lemmatize("running") == "run"
    assert Lemma.lemmatize("ran") == "run"
    assert Lemma.lemmatize("runs") == "run"
    assert Lemma.lemmatize("cats") == "cat"
    assert Lemma.lemmatize("mice") == "mouse"
  end

  test "case-insensitive lookup" do
    assert Lemma.lemmatize("Running") == "run"
    assert Lemma.lemmatize("RUNNING") == "run"
  end

  test "unknown words return unchanged" do
    assert Lemma.lemmatize("xyznotaword") == "xyznotaword"
    assert Lemma.lemmatize("zzzzzzz") == "zzzzzzz"
  end

  test "lemmatize_text preserves whitespace and punctuation" do
    assert Lemma.lemmatize_text("the cats are running fast.") == "the cat be run fast."
  end

  test "known?/2" do
    assert Lemma.known?("running") == true
    assert Lemma.known?("xyznotaword") == false
  end

  test "an uncached language has no lemmas when auto-download is disabled" do
    Application.delete_env(:text, :auto_download_lemma_data)
    language = "unloaded-#{System.unique_integer([:positive])}"

    assert Lemma.lemmatize("Running", language: language) == "Running"
    assert Lemma.lemmatize_text("cats running", language: language) == "cats running"
    refute Lemma.known?("running", language: language)
  end

  test "load_language/1 returns the config hint for an uncached language" do
    Application.delete_env(:text, :auto_download_lemma_data)
    language = "unloaded-#{System.unique_integer([:positive])}"

    assert {:error, %ArgumentError{message: message}} = Lemma.load_language(language)
    assert message =~ "auto_download_lemma_data"
  end

  test "language input accepts atom, string, and BCP-47" do
    assert Lemma.lemmatize("running", language: :en) == "run"
    assert Lemma.lemmatize("running", language: "en") == "run"
    assert Lemma.lemmatize("running", language: "en-US") == "run"
  end

  describe "invalid input" do
    test "text that is not a valid UTF-8 string lemmatizes to an empty string" do
      for text <- [nil, 1, :x, %{}, ~c"cats", [], <<0xFF, 0xFE>>] do
        assert Lemma.lemmatize(text) == ""
        assert Lemma.lemmatize_text(text) == ""
        refute Lemma.known?(text)
      end
    end

    test "invalid options take the default language" do
      for options <- [nil, "x", 1, [1, 2], [language: %{}], [language: nil], [language: 1]] do
        assert Lemma.lemmatize("running", options) == "run"

        assert Lemma.lemmatize_text("cats running", options) ==
                 Lemma.lemmatize_text("cats running")

        assert Lemma.known?("running", options)
      end
    end

    test "load_language/2 returns an error for a path it cannot read" do
      assert {:error, %File.Error{reason: :enoent}} =
               Lemma.load_language(:xx_test, "/definitely/not/a/path.txt")

      assert {:error, %ArgumentError{}} = Lemma.load_language(:xx_test, nil)
    end

    @tag :tmp_dir
    test "load_language/2 skips lines that are not a valid lemma and form", %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "lemmatization-xx.txt")
      File.write!(path, "go\tgoes\n" <> <<0xFF>> <> "\tbad\nnoform\n")

      assert Lemma.load_language(:xx_skip_test, path) == :ok
      assert Lemma.lemmatize("goes", language: :xx_skip_test) == "go"
      refute Lemma.known?("noform", language: :xx_skip_test)
    end
  end
end
