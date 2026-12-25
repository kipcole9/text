defmodule Text.Language.Classifier.Fasttext.DictionaryTest do
  use ExUnit.Case, async: true

  doctest Text.Language.Classifier.Fasttext.Dictionary

  alias Text.Language.Classifier.Fasttext.Dictionary

  # A dictionary header for `size` entries, of which `nlabels` are
  # labels, with no prune index.
  defp header(size, nlabels) do
    nwords = size - nlabels

    <<size::little-signed-32, nwords::little-signed-32, nlabels::little-signed-32,
      0::little-signed-64, -1::little-signed-64>>
  end

  defp entry(word, count, type) do
    <<word::binary, 0, count::little-signed-64, type::little-signed-8>>
  end

  describe "decode/1" do
    test "decodes words and labels" do
      binary = header(2, 1) <> entry("cat", 3, 0) <> entry("__label__en", 1, 1) <> "rest"

      assert {:ok, dictionary, "rest"} = Dictionary.decode(binary)
      assert Dictionary.labels(dictionary) == ["en"]
    end

    test "a word with no terminating null is an error" do
      assert Dictionary.decode(header(1, 0) <> "cat") == {:error, :unterminated_word}
    end

    test "an entry cut short after its word is an error" do
      assert Dictionary.decode(header(1, 0) <> "cat" <> <<0, 1, 2, 3>>) ==
               {:error, :truncated_entry}
    end

    test "an entry type other than word or label is an error" do
      assert Dictionary.decode(header(1, 0) <> entry("cat", 3, 7)) ==
               {:error, {:unknown_entry_type, 7}}
    end

    test "a truncated header is an error" do
      assert Dictionary.decode(<<1, 2, 3>>) == {:error, :truncated_dictionary_header}
    end
  end

  describe "labels/1 — invalid input" do
    test "is empty for something that is not a dictionary" do
      for bad <- [nil, 1, %{}, %Dictionary{entries: nil}] do
        assert Dictionary.labels(bad) == []
      end
    end
  end
end
