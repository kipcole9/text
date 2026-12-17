defmodule Text.CacheTest do
  use ExUnit.Case, async: true
  doctest Text.Cache

  alias Text.Cache

  defp data(words) do
    %{maps: %{words: words}, meta: %{size: map_size(words)}}
  end

  describe "table/3" do
    test "loads a table once and serves it from the cache" do
      name = make_ref()
      parent = self()

      loader = fn ->
        send(parent, :loaded)
        {:ok, data(%{"a" => 1, "b" => 2})}
      end

      assert {:ok, table} = Cache.table(__MODULE__, name, loader)
      assert {:ok, ^table} = Cache.table(__MODULE__, name, loader)
      assert_received :loaded
      refute_received :loaded

      assert Cache.get(table, :words, "b", nil) == 2
      assert Cache.get(table, :words, "z", :none) == :none
      assert is_nil(Cache.get(table, :other, "a", nil))
      assert Cache.to_map(table, :words) == %{"a" => 1, "b" => 2}
      assert table.meta == %{size: 2}
    end

    test "remembers a table with no data as missing" do
      name = make_ref()
      parent = self()

      loader = fn ->
        send(parent, :loaded)
        :error
      end

      assert Cache.table(__MODULE__, name, loader) == :error
      assert Cache.table(__MODULE__, name, loader) == :error
      assert_received :loaded
      refute_received :loaded
      assert Cache.cached(__MODULE__, name) == :error
    end
  end

  describe "store/3" do
    test "replaces a table and drops the old rows" do
      name = make_ref()
      old = Cache.store(__MODULE__, name, data(%{"a" => 1}))
      new = Cache.store(__MODULE__, name, data(%{"b" => 2}))

      assert {:ok, ^new} = Cache.cached(__MODULE__, name)
      assert is_nil(Cache.get(new, :words, "a", nil))
      assert Cache.get(new, :words, "b", nil) == 2
      assert Cache.to_map(old, :words) == %{}
    end
  end

  describe "fetch/1, put/2 and delete/1" do
    test "keep and drop single values" do
      key = {__MODULE__, make_ref()}

      assert Cache.fetch(key) == :error
      assert Cache.put(key, :value) == :ok
      assert Cache.fetch(key) == {:ok, :value}
      assert Cache.delete(key) == :ok
      assert Cache.fetch(key) == :error
    end

    test "delete_tagged/1 drops every key under a tag" do
      tag = {__MODULE__, make_ref()}
      Cache.put_many([{{tag, 1}, :one}, {{tag, 2}, :two}])

      assert Cache.delete_tagged(tag) == :ok
      assert Cache.fetch({tag, 1}) == :error
      assert Cache.fetch({tag, 2}) == :error
    end
  end
end
