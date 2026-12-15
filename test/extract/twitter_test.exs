defmodule Text.Extract.TwitterTest do
  use ExUnit.Case, async: true

  alias Text.Extract.Twitter
  alias Text.Extract.Url

  setup do
    {:ok, record} = Url.validate("http://t.co/abc", {0, 15})
    %{record: record}
  end

  describe "apply/2" do
    test "applies the quirks to a URL record", %{record: record} do
      assert {:ok, %{url: "http://t.co/abc"}} = Twitter.apply({:ok, record}, "")
    end

    test "an error from an earlier step passes through unchanged" do
      assert Twitter.apply({:error, :invalid_tld}, "") == {:error, :invalid_tld}
    end

    test "a record missing a field or with a field of the wrong type is invalid input",
         %{record: record} do
      invalid = [
        %{},
        Map.delete(record, :query),
        Map.delete(record, :span),
        %{record | url: nil},
        %{record | ascii: 1},
        %{record | host: nil},
        %{record | scheme: :http},
        %{record | path: 1},
        %{record | span: {-1, 15}},
        %{record | span: nil}
      ]

      for bad <- invalid do
        assert Twitter.apply({:ok, bad}, "") == {:error, :invalid_input},
               "record #{inspect(bad)}"
      end
    end

    test "anything that is not {:ok, record} or {:error, reason} is invalid input" do
      for wrapped <- [nil, :ok, {:ok, :x}, {:ok, "x"}, {:x, %{}}, %{}] do
        assert Twitter.apply(wrapped, "") == {:error, :invalid_input}
      end
    end

    test "a text argument that is not a string does not matter", %{record: record} do
      assert {:ok, _record} = Twitter.apply({:ok, record}, nil)
    end
  end
end
