defmodule Text.Extract.UrlTest do
  use ExUnit.Case, async: true

  alias Text.Extract.Url

  describe "validate/3" do
    test "ignores invalid options and applies the defaults" do
      expected = Url.validate("http://example.com", {0, 18})

      for options <- [
            nil,
            "x",
            %{},
            [:x],
            [tld_mode: :bogus],
            [schemes: nil],
            [twitter_quirks: 1]
          ] do
        assert Url.validate("http://example.com", {0, 18}, options) == expected
      end
    end

    test "a candidate that is not valid UTF-8 is invalid input" do
      assert Url.validate(<<"http://ex", 0xFF, "ample.com">>, {0, 18}) == {:error, :invalid_input}
    end

    test "a candidate that is not a string is invalid input" do
      for candidate <- [nil, 1, :x, ~c"x"] do
        assert Url.validate(candidate, {0, 18}) == {:error, :invalid_input}
      end
    end

    test "a span that is not two non-negative integers is invalid input" do
      for span <- [nil, {0}, {-1, 18}, {0, -1}, {1.5, 18}, {:a, :b}, [0, 18]] do
        assert Url.validate("http://example.com", span) == {:error, :invalid_input}
      end
    end
  end
end
