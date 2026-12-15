defmodule Text.Extract.TldTest do
  use ExUnit.Case, async: true

  alias Text.Extract.Tld

  describe "tld?/2" do
    test "a label that is not valid UTF-8 is not a TLD in either mode" do
      refute Tld.tld?(<<"co", 0xFF>>)
      refute Tld.tld?(<<"co", 0xFF>>, :any)
    end

    test "a label that is not a string is not a TLD" do
      for label <- [nil, 1, :com, ~c"com"] do
        refute Tld.tld?(label)
      end
    end

    test "an unknown mode matches nothing" do
      refute Tld.tld?("com", :bogus)
      refute Tld.tld?("com", nil)
    end
  end
end
