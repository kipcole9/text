defmodule Text.HyphenationTest do
  use ExUnit.Case, async: true
  doctest Text.Hyphenation

  alias Text.Hyphenation

  describe "points/2" do
    test "common multi-syllable English words" do
      assert Hyphenation.points("hyphenation") == [2, 6]
      assert Hyphenation.points("algorithm") == [2, 4]
      assert Hyphenation.points("photosynthesis") == [3, 5, 8, 11]
    end

    test "applies left_min and right_min" do
      # Default 2/3 for English; relaxed gives more points.
      assert Hyphenation.points("computer") == [3]
      assert Hyphenation.points("computer", right_min: 1) == [3, 6]
    end

    test "very short words yield no points" do
      assert Hyphenation.points("a") == []
      assert Hyphenation.points("cat") == []
      assert Hyphenation.points("the") == []
    end

    test "is case-insensitive" do
      assert Hyphenation.points("Hyphenation") == Hyphenation.points("hyphenation")
      assert Hyphenation.points("HYPHENATION") == Hyphenation.points("hyphenation")
    end

    test "exception list overrides patterns" do
      # "associate" is in DEK's exception list as as-so-ciate
      assert Hyphenation.points("associate") == [2, 4]
    end
  end

  describe "hyphenate/2" do
    test "default '-' hyphen" do
      assert Hyphenation.hyphenate("hyphenation") == "hy-phen-ation"
      assert Hyphenation.hyphenate("photosynthesis") == "pho-to-syn-the-sis"
    end

    test "custom hyphen" do
      assert Hyphenation.hyphenate("hyphenation", hyphen: "·") == "hy·phen·ation"
      assert Hyphenation.hyphenate("hyphenation", hyphen: "­") == "hy­phen­ation"
    end

    test "no break points returns word unchanged" do
      assert Hyphenation.hyphenate("cat") == "cat"
      assert Hyphenation.hyphenate("a") == "a"
    end
  end

  describe "count/2" do
    test "uses lax minima to count syllables" do
      assert Hyphenation.count("hyphenation") == 3
      assert Hyphenation.count("computer") == 3
      assert Hyphenation.count("photosynthesis") == 5
    end

    test "single-syllable words return 1" do
      assert Hyphenation.count("cat") == 1
      assert Hyphenation.count("the") == 1
      assert Hyphenation.count("strength") == 1
    end
  end

  describe "load_language/3" do
    test "an unknown language has no break points with auto-download disabled" do
      Application.delete_env(:text, :auto_download_hyphenation_data)

      assert Hyphenation.points("hello", language: :nonexistent_xyz) == []
      assert Hyphenation.hyphenate("hello", language: :nonexistent_xyz) == "hello"
      assert Hyphenation.count("hello", language: :nonexistent_xyz) == 1
    end

    test "returns errors for a path it cannot read, a non-atom language or invalid UTF-8" do
      assert {:error, %File.Error{reason: :enoent}} =
               Hyphenation.load_language(:xx_test, "/definitely/not/a/path.tex")

      assert {:error, %ArgumentError{}} = Hyphenation.load_language(:xx_test, nil, [])
      assert {:error, %ArgumentError{}} = Hyphenation.load_language("en", [])
      assert {:error, %ArgumentError{}} = Hyphenation.load_language(nil)
    end

    @tag :tmp_dir
    test "returns an error for a pattern file that is not valid UTF-8", %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "hyph-xx.tex")
      File.write!(path, "\\patterns{" <> <<0xFF>> <> "1a}")

      assert {:error, %ArgumentError{}} = Hyphenation.load_language(:xx_invalid_test, path)
    end

    @tag :tmp_dir
    test "a file included by a pattern file is read from beside it", %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "hyph-xx.tex")

      File.write!(path, """
      % hyphenmins:
      %     typesetting:
      %         left: 1
      %         right: 1
      \\input hyph-shared.tex
      \\hyphenation{ab-ba}
      """)

      # Without the included file there are no patterns, which is an error
      # rather than a language that never hyphenates.
      assert {:error, %File.Error{reason: :enoent}} =
               Hyphenation.load_language(:xx_include_test, path)

      File.write!(Path.join(tmp_dir, "hyph-shared.tex"), """
      % hyphenmins:
      %     typesetting:
      %         left: 3
      %         right: 3
      \\patterns{a1b}
      """)

      assert Hyphenation.load_language(:xx_include_test, path) == :ok
      assert Hyphenation.points("cabab", language: :xx_include_test) == [2, 4]
      assert Hyphenation.points("abba", language: :xx_include_test) == [2]
    end

    test "loaded language is registered and queryable" do
      tex = Path.join(:code.priv_dir(:text), "hyphenation/hyph-en-us.tex")
      assert :ok == Hyphenation.load_language(:test_lang, tex, left_min: 2, right_min: 3)
      assert Hyphenation.points("hyphenation", language: :test_lang) == [2, 6]
    end
  end

  describe "language input shapes" do
    test "BCP-47 string with US territory resolves to en-us" do
      assert Hyphenation.points("hyphenation", language: "en-US") ==
               Hyphenation.points("hyphenation", language: :en)
    end

    test "atom :en defaults to en-us patterns" do
      assert Hyphenation.points("computer", language: :en) ==
               Hyphenation.points("computer", language: "en-us")
    end

    test "string with underscore separator (Java-style) is normalised" do
      assert Hyphenation.points("hyphenation", language: "en_US") ==
               Hyphenation.points("hyphenation", language: :en)
    end

    test "BCP-47 region falls back to language default when not a known variant" do
      # "en-CA" is not in @hyphenation_tags; falls back to en (→ en-us).
      assert Hyphenation.points("hyphenation", language: "en-CA") ==
               Hyphenation.points("hyphenation", language: :en)
    end
  end

  describe "bundled language packs" do
    test "de, fr, es, it, nl, pt are all loadable with zero I/O" do
      # No data-dir overrides, no auto-download — these must work
      # purely from the compile-time embedded data.
      Application.delete_env(:text, :auto_download_hyphenation_data)

      for {lang, word} <- [
            {:de, "Wassersport"},
            {:fr, "anticonstitutionnellement"},
            {:es, "computadora"},
            {:it, "computazione"},
            {:nl, "computerwetenschap"},
            {:pt, "computador"}
          ] do
        points = Hyphenation.points(word, language: lang)
        assert is_list(points)
        assert points != [], "expected #{lang}: #{word} to have break points"
      end
    end
  end

  describe "tag resolution defaults" do
    test "ambiguous languages map to common variants" do
      # We can verify these without auto-download by checking
      # the cached lookup happens against the right tag. The
      # easiest way: load the en-us bundle via these aliases and
      # confirm consistency with :en.
      for alias_input <- [:en, "en", "EN", "en-US", "en_US"] do
        assert Hyphenation.points("hyphenation", language: alias_input) ==
                 Hyphenation.points("hyphenation", language: :en)
      end
    end
  end

  describe "Text.Data integration" do
    setup do
      # Use an isolated cache directory for these tests so they don't
      # touch the user's real ~/.cache/text or share state across runs.
      tmp = Path.join(System.tmp_dir!(), "text-hyph-test-#{System.unique_integer([:positive])}")
      File.mkdir_p!(tmp)

      previous = Application.get_env(:text, :data_dir)
      Application.put_env(:text, :data_dir, tmp)

      on_exit(fn ->
        File.rm_rf!(tmp)

        if previous do
          Application.put_env(:text, :data_dir, previous)
        else
          Application.delete_env(:text, :data_dir)
        end
      end)

      %{tmp: tmp}
    end

    test "language pack is picked up from :data_dir without download", %{tmp: tmp} do
      # Simulate a previously-downloaded German pack by copying the bundled
      # English file under the German filename. We only care that the
      # discovery path works; the actual patterns don't matter here.
      hyph_dir = Path.join(tmp, "hyphenation")
      File.mkdir_p!(hyph_dir)
      bundled = Path.join(:code.priv_dir(:text), "hyphenation/hyph-en-us.tex")
      File.cp!(bundled, Path.join(hyph_dir, "hyph-de-1996.tex"))

      Application.delete_env(:text, :auto_download_hyphenation_data)

      # Should succeed without auto-download being enabled because the
      # file is already in :data_dir.
      assert Hyphenation.points("hyphenation", language: :de)
             |> is_list()
    end

    test "a language pack that includes another finds it in :data_dir", %{tmp: tmp} do
      Application.delete_env(:text, :auto_download_hyphenation_data)
      hyph_dir = Path.join(tmp, "hyphenation")
      File.mkdir_p!(hyph_dir)
      File.write!(Path.join(hyph_dir, "hyph-nb.tex"), "\\input hyph-no.tex\n")

      assert {:error, %ArgumentError{message: message}} = Hyphenation.load_language(:nb)
      assert message =~ "hyph-no.tex"

      File.write!(Path.join(hyph_dir, "hyph-no.tex"), "\\patterns{o1r}\n")

      assert Hyphenation.load_language(:nb) == :ok
      assert Hyphenation.hyphenate("favoritt", language: :nb) == "favo-ritt"
    end

    test "load_language/1 returns the config hint with auto-download disabled" do
      Application.delete_env(:text, :auto_download_hyphenation_data)

      # A unique language atom that is not cached by another test.
      language = :"missing-#{System.unique_integer([:positive])}"

      assert {:error, %ArgumentError{message: message}} = Hyphenation.load_language(language)
      assert message =~ "auto_download_hyphenation_data"
    end
  end

  describe "combining marks and normalization" do
    # Precomposed words with the breaks TeX gives them.
    @accented [
      {:fr, "re-pré-sen-ta-tion"},
      {:fr, "gé-né-ra-li-té"},
      {:de, "Über-grö-ßen"},
      {:es, "ave-ri-gua-ción"},
      {:pt, "co-mu-ni-ca-ção"},
      {:nl, "ge-ïn-te-res-seer-de"},
      {:it, "uni-ver-si-tà"}
    ]

    test "a word has the same breaks composed and decomposed, and keeps its form" do
      for {language, expected} <- @accented, form <- [:nfc, :nfd] do
        word =
          expected
          |> String.replace("-", "")
          |> String.normalize(form)

        assert Hyphenation.hyphenate(word, language: language) == String.normalize(expected, form)
      end
    end

    test "points, minima and syllables count graphemes" do
      composed = String.normalize("représentation", :nfc)
      decomposed = String.normalize("représentation", :nfd)

      for options <- [[], [left_min: 3], [left_min: 4], [right_min: 5]] do
        options = [language: :fr] ++ options

        assert Hyphenation.points(decomposed, options) == Hyphenation.points(composed, options)
        assert Hyphenation.count(decomposed, options) == Hyphenation.count(composed, options)
      end
    end

    test "the length limit is the same for both forms" do
      composed = String.duplicate("é", 128)
      decomposed = String.normalize(composed, :nfd)
      too_long = String.normalize(composed <> "é", :nfd)

      assert Hyphenation.points(decomposed, language: :fr) ==
               Hyphenation.points(composed, language: :fr)

      assert Hyphenation.points(too_long, language: :fr) == []
    end

    @tag :tmp_dir
    test "a break never separates a letter from its marks", %{tmp_dir: tmp_dir} do
      # Excerpts of the Hindi and Tamil patterns.
      hindi = load_patterns(tmp_dir, :xx_hindi_test, "ा1 ि1 1क 1त 1ब 2क् 2्1")
      assert Hyphenation.hyphenate("किताब", hindi) == "कि-ता-ब"

      # A break is allowed between the consonants of a pair.
      tamil = load_patterns(tmp_dir, :xx_tamil_test, "1க 1ம 2க்1 2ம்1 2்1")
      assert Hyphenation.hyphenate("பக்கம்", tamil) == "பக்-கம்"
      assert Hyphenation.points("பக்கம்", tamil) == [2]

      # Only a break inside a grapheme is possible here, so there is none.
      marks = load_patterns(tmp_dir, :xx_marks_test, "m1\u0303")
      assert Hyphenation.points("am\u0303a", marks) == []
    end

    @tag :tmp_dir
    test "decomposed patterns and exceptions match both forms", %{tmp_dir: tmp_dir} do
      patterns = String.normalize("é1t", :nfd)
      exceptions = String.normalize("é-té-s", :nfd)
      options = load_patterns(tmp_dir, :xx_decomposed_test, patterns, exceptions)

      for form <- [:nfc, :nfd] do
        assert Hyphenation.points(String.normalize("bété", form), options) == [2]
        assert Hyphenation.points(String.normalize("étés", form), options) == [1, 3]
      end
    end

    defp load_patterns(tmp_dir, language, patterns, exceptions \\ "") do
      path = Path.join(tmp_dir, "hyph-#{language}.tex")
      File.write!(path, "\\patterns{\n#{patterns}\n}\n\\hyphenation{\n#{exceptions}\n}\n")

      assert Hyphenation.load_language(language, path, left_min: 1, right_min: 1) == :ok
      [language: language]
    end
  end

  describe "invalid input" do
    test "a word that is not a valid UTF-8 string has no break points" do
      for word <- [nil, 1, :x, %{}, ~c"hyphenation", [], <<0xFF, 0xFE>>] do
        assert Hyphenation.points(word) == []
        assert Hyphenation.hyphenate(word) == ""
        assert Hyphenation.count(word) == 0
      end
    end

    test "a word longer than the limit is returned unchanged, quickly" do
      word = String.duplicate("hyphenation", 1000)

      # Loads the language table, which is not part of what is timed.
      _loaded = Hyphenation.hyphenate("hyphenation")

      {microseconds, result} = :timer.tc(fn -> Hyphenation.hyphenate(word) end)

      assert result == word
      assert Hyphenation.points(word) == []
      assert Hyphenation.count(word) == 1
      assert microseconds < 100_000
    end

    test "invalid options are ignored and the defaults apply" do
      for options <- [
            nil,
            "x",
            1,
            [1, 2],
            [left_min: -1],
            [right_min: "3"],
            [hyphen: 1],
            [hyphen: <<0xFF>>],
            [language: %{}]
          ] do
        assert Hyphenation.hyphenate("hyphenation", options) ==
                 Hyphenation.hyphenate("hyphenation")
      end

      assert Hyphenation.count("hyphenation", left_min: "x") == Hyphenation.count("hyphenation")
    end
  end
end
