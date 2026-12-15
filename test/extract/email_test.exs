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

    test "a candidate with no @ has no local part" do
      assert Email.validate("example.com", {0, 11}) == {:error, :no_local}
    end

    test "the address splits at its last @" do
      # Split at the first @ this would be local `a` and host `b@example.com`.
      assert Email.validate("a@b@example.com", {0, 15}) == {:error, :invalid_local}
    end

    test ":strict_idn refuses a host that fails the UTS #39 checks" do
      assert {:ok, _record} = Email.validate("bob@xn--80ak6aa92e.com", {0, 22})

      assert Email.validate("bob@xn--80ak6aa92e.com", {0, 22}, strict_idn: true) ==
               {:error, :mixed_script}

      assert {:ok, _record} =
               Email.validate("bob@xn--80ak6aa92e.com", {0, 22},
                 strict_idn: [allowed_confusable_scripts: [:cyrillic]]
               )
    end

    test "a candidate that is not valid UTF-8 is invalid input" do
      assert Email.validate(<<"al", 0xFF, "ice@example.com">>, {0, 17}) ==
               {:error, :invalid_input}
    end

    test "a candidate that is not a string is invalid input" do
      for candidate <- [nil, 1, :x, ~c"x"] do
        assert Email.validate(candidate, {0, 17}) == {:error, :invalid_input}
      end
    end

    test "a span that is not two non-negative integers is invalid input" do
      for span <- [nil, {0}, {-1, 18}, {0, -1}, {1.5, 18}, {:a, :b}, [0, 18]] do
        assert Email.validate("alice@example.com", span) == {:error, :invalid_input}
      end
    end
  end
end
