defmodule Text.Extract.OptionsTest do
  use ExUnit.Case, async: true

  alias Text.Extract.Options

  describe "normalize/1" do
    test "keeps known options with valid values, in order" do
      options = [
        eai: false,
        require_scheme: true,
        strict_idn: false,
        twitter_quirks: false,
        tld_mode: :any,
        href_scheme: :http,
        schemes: ["http"],
        url_attrs: [class: "u"],
        email_attrs: [class: "e"]
      ]

      assert Options.normalize(options) == options
    end

    test "keeps one-argument renderers" do
      renderer = fn entity -> entity end

      assert Options.normalize(url_renderer: renderer, email_renderer: renderer) ==
               [url_renderer: renderer, email_renderer: renderer]
    end

    test "drops unknown keys and invalid values" do
      assert Options.normalize(
               unknown: true,
               eai: "no",
               tld_mode: :bogus,
               href_scheme: "http",
               schemes: 5,
               url_renderer: fn -> :x end
             ) == []
    end

    test "drops entries that are not two-element tuples with an atom key" do
      assert Options.normalize([:x, {"eai", false}, {:eai, false, :x}, {:eai, false}]) ==
               [eai: false]
    end

    test "a later valid entry is kept when an earlier one is invalid" do
      assert Options.normalize(tld_mode: :bogus, tld_mode: :any) == [tld_mode: :any]
    end

    test ":schemes keeps only strings, and wraps a single string" do
      assert Options.normalize(schemes: ["http", :ftp, nil, "https"]) ==
               [schemes: ["http", "https"]]

      assert Options.normalize(schemes: "https") == [schemes: ["https"]]
    end

    test "a map is normalised like a keyword list" do
      assert Options.normalize(%{strict_idn: false, tld_mode: :bogus}) == [strict_idn: false]
    end

    test ":strict_idn true is the same as an empty list of checks" do
      assert Options.normalize(strict_idn: true) == [strict_idn: []]
    end

    test ":strict_idn keeps valid UTS #39 checks and drops the rest" do
      options = [
        strict_idn: [
          {:restriction_level, :highly_restrictive},
          {:restriction_level, :bogus},
          {:allowed_confusable_scripts, [:cyrillic, "greek", 1]},
          {:allowed_confusable_scripts, :cyrillic},
          {:other, true},
          :not_a_pair
        ]
      ]

      assert Options.normalize(options) == [
               strict_idn: [
                 restriction_level: :highly_restrictive,
                 allowed_confusable_scripts: [:cyrillic]
               ]
             ]
    end

    test ":strict_idn of any other shape is dropped" do
      for value <- [nil, 1, "yes", %{}, {:restriction_level, :ascii_only}] do
        assert Options.normalize(strict_idn: value) == []
      end
    end

    test "anything other than a list or map is no options" do
      for options <- [nil, "x", :x, 7, {:eai, false}] do
        assert Options.normalize(options) == []
      end
    end

    test "an improper list ends at its tail" do
      assert Options.normalize([{:eai, false} | :tail]) == [eai: false]
    end
  end
end
