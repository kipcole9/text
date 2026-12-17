defmodule Text.Language.Classifier.Fasttext.HuffmanTreeTest do
  use ExUnit.Case, async: true
  doctest Text.Language.Classifier.Fasttext.HuffmanTree

  alias Text.Language.Classifier.Fasttext.HuffmanTree

  describe "invalid input" do
    test "build/1 is nil for anything but a non-empty list of counts" do
      for counts <- [nil, 1, [], [-1], [1, :x], [1 | 2], %{}] do
        assert is_nil(HuffmanTree.build(counts))
      end
    end

    test "root/1, node_at/2 and leaf?/2 tolerate a non-tree and a bad index" do
      tree = HuffmanTree.build([5, 3, 1])

      for bad <- [nil, 1, %{}] do
        assert is_nil(HuffmanTree.root(bad))
        assert is_nil(HuffmanTree.node_at(bad, 0))
        refute HuffmanTree.leaf?(bad, 0)
      end

      for index <- [-1, 99, :x] do
        assert is_nil(HuffmanTree.node_at(tree, index))
        refute HuffmanTree.leaf?(tree, index)
      end

      assert HuffmanTree.leaf?(tree, 0)
    end
  end
end
