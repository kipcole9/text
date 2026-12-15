defmodule Text.Extract.LinkTest do
  use ExUnit.Case, async: true

  alias Text.Extract.Link

  describe "shrink/1" do
    test "a candidate that is not valid UTF-8 shrinks to nothing" do
      assert Link.shrink(<<"http://example.com/", 0xFF>>) == ""
    end

    test "a candidate that is not a string shrinks to nothing" do
      for candidate <- [nil, 1, :x, ~c"http://example.com"] do
        assert Link.shrink(candidate) == ""
      end
    end
  end
end
