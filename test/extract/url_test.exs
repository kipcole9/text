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
  end
end
