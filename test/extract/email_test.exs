defmodule Text.Extract.EmailTest do
  use ExUnit.Case, async: true

  alias Text.Extract.Email

  describe "validate/3" do
    test "ignores invalid options and applies the defaults" do
      expected = Email.validate("alice@example.com", {0, 17})

      for options <- [nil, "x", %{}, [:x], [tld_mode: :bogus], [eai: "no"], [strict_idn: 1]] do
        assert Email.validate("alice@example.com", {0, 17}, options) == expected
      end
    end
  end
end
