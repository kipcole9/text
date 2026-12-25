defmodule Text.CacheSupervisionTest do
  # Stops the `:text` application, so it must not run beside other
  # tests.
  use ExUnit.Case, async: false

  alias Text.{Cache, Emoji, Hyphenation, Lemma, Truecase, WordFreq}

  setup do
    :ok = Application.stop(:text)
    on_exit(fn -> {:ok, _apps} = Application.ensure_all_started(:text) end)
  end

  test "every function works, uncached, without the cache" do
    refute Cache.running?()

    assert WordFreq.rank("you") == 1

    assert WordFreq.top(2)
           |> length() == 2

    assert Lemma.lemmatize("running") == "run"
    assert Hyphenation.hyphenate("hyphenation") == "hy-phen-ation"
    assert Emoji.demojize("😀") == ":grinning_face:"
    assert Truecase.truecase("nasa") == "NASA"
  end

  test "functions that keep what they are given say the cache is not running" do
    assert {:error, %RuntimeError{}} = Emoji.add_emoji(%{"🫎" => "moose_test"})
    assert {:error, %RuntimeError{}} = Truecase.add_terms(%{"acmex" => "AcmeX"})
  end

  test "a host can own the cache in its own supervision tree" do
    {:ok, supervisor} = Supervisor.start_link([Cache], strategy: :one_for_one)

    assert Cache.running?()
    assert WordFreq.rank("you") == 1
    assert {:ok, _table} = Cache.cached(WordFreq, "en")
    assert Emoji.add_emoji(%{"🫎" => "moose_test"}) == :ok
    assert Emoji.demojize("🫎") == ":moose_test:"

    :ok = Supervisor.stop(supervisor)
    refute Cache.running?()
  end
end
