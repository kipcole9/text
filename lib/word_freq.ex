defmodule Text.WordFreq do
  @moduledoc """
  Word frequency lookup tables.

  A drop-in equivalent of Python's
  [`wordfreq`](https://pypi.org/project/wordfreq/) for the use cases
  that matter most: ranking candidate words during spell correction,
  filtering rare-but-not-OOV terms in keyword extraction, and
  reporting how common a word is on a human-readable scale.

  ### Bundled and on-demand language packs

  Seven frequency tables are bundled at compile time and loaded
  with zero I/O on first lookup: `en`, `de`, `fr`, `es`, `it`, `nl`
  and `pt`. Each holds the top 30,000 entries of Hermit Dave's
  [FrequencyWords](https://github.com/hermitdave/FrequencyWords) list
  for the OpenSubtitles 2018 corpus, licensed CC-BY-SA 4.0.

  The corpus is film and television subtitles, so the counts reflect
  spoken language: in English `you` ranks above `the`, and technical
  terms such as `login` may be missing. The lists split contractions
  into two entries, so `don't` is counted as `don` and `'t`.

  Other languages are resolved through `Text.Data` from the cache
  directory (`:data_dir`/`wordfreq/`, default
  `~/.cache/text/wordfreq/`). There is no canonical per-language
  download URL for word-frequency data, so auto-download is not
  configured by default; set `auto_download_wordfreq_data: true`
  and call `load_language/2` with an explicit URL/path when you
  have a frequency table to register, or drop pre-built
  `<lang>.tsv` files (with `<word>\\t<count>` per line) into the
  cache directory.

  Frequency tables are loaded lazily on first access and kept in
  `Text.Cache`, one row per word, so subsequent calls are essentially
  free. A language with no table is remembered as missing for a minute.

  ### Language input shapes

  Every option that takes a `:language` accepts an atom (`:fr`), a
  string (`"fr"`, `"fr-CA"`), or a `Localize.LanguageTag`. The base
  language subtag is used for lookup.

  ### Zipf scale

  The Zipf scale, popularised by Marc Brysbaert and reproduced by
  the Python `wordfreq` library, expresses frequency as
  `log10(count_per_billion) = log10(frequency) + 9`. Useful values:

  * 7+ — extremely common (`the`, `of`, `and`).

  * 5-6 — common conversational vocabulary.

  * 3-4 — recognisable, less frequent.

  * 1-2 — rare or technical.

  * 0   — not in the corpus at all.

  """

  alias Text.Cache
  alias Text.Cache.Table
  alias Text.Data

  # Languages with bundled compile-time frequency tables. Each
  # `priv/wordfreq/<lang>.tsv` is read at compile time and embedded
  # into `@bundled` so first-call lookup is zero-I/O.
  #
  # The data is the first 30,000 lines of each `<lang>_50k.txt` under
  # `content/2018` in Hermit Dave's
  # [FrequencyWords](https://github.com/hermitdave/FrequencyWords)
  # (OpenSubtitles 2018, CC-BY-SA 4.0), with a tab as the separator.
  @bundled_langs ~w(en de fr es it nl pt)

  for lang <- @bundled_langs do
    @external_resource "priv/wordfreq/#{lang}.tsv"
  end

  @doc """
  Returns the raw corpus count of a word in the chosen language.

  ### Arguments

  * `word` is a string. The lookup is case-insensitive.

  ### Options

  * `:language` is the language. The default is `:en`. A language
    with no frequency table, bundled or in the cache directory, is
    treated as an empty table.

  ### Returns

  * A non-negative integer count. Returns `0` for unknown words, and
    for a `word` that is not a valid UTF-8 string.

  ### Examples

      iex> Text.WordFreq.count("the") > Text.WordFreq.count("rare")
      true

      iex> Text.WordFreq.count("the_definitely_not_a_real_word_xyz")
      0

  """
  @spec count(String.t(), keyword()) :: non_neg_integer()
  def count(word, options \\ []) do
    case word_entry(word, options) do
      {:ok, {count, _rank}, _table} -> count
      :error -> 0
    end
  end

  @doc """
  Returns the normalised frequency of a word: count divided by the
  corpus total.

  ### Arguments

  * `word` is a string.

  ### Options

  * `:language` is the language. The default is `:en`. A language
    with no frequency table, bundled or in the cache directory, is
    treated as an empty table.

  ### Returns

  * A float between `0.0` and `1.0`. Returns `0.0` for unknown words,
    and for a `word` that is not a valid UTF-8 string.

  ### Examples

      iex> Text.WordFreq.frequency("the") > 0.0
      true

      iex> Text.WordFreq.frequency("definitely_not_a_real_word_xyz")
      0.0

  """
  @spec frequency(String.t(), keyword()) :: float()
  def frequency(word, options \\ []) do
    case word_entry(word, options) do
      {:ok, {count, _rank}, %Table{meta: %{total: total}}} -> share(count, total)
      :error -> 0.0
    end
  end

  defp share(count, total) when is_integer(count) and count > 0 and total > 0 do
    count / total
  end

  defp share(_count, _total) do
    0.0
  end

  @doc """
  Returns the Zipf score of a word: `log10(frequency) + 9`.

  ### Arguments

  * `word` is a string.

  ### Options

  * `:language` is the language. The default is `:en`. A language
    with no frequency table, bundled or in the cache directory, is
    treated as an empty table.

  ### Returns

  * A float Zipf score, or `0.0` for unknown words and for a `word`
    that is not a valid UTF-8 string.

  ### Examples

      iex> Text.WordFreq.zipf("the") > 6.0
      true

      iex> Text.WordFreq.zipf("definitely_not_a_real_word_xyz")
      0.0

  """
  @spec zipf(String.t(), keyword()) :: float()
  def zipf(word, options \\ []) do
    case frequency(word, options) do
      f when f == 0.0 -> 0.0
      f -> :math.log10(f) + 9
    end
  end

  @doc """
  Returns the descending-frequency rank of a word.

  Rank `1` is the most frequent word in the corpus.

  ### Arguments

  * `word` is a string.

  ### Options

  * `:language` is the language. The default is `:en`. A language
    with no frequency table, bundled or in the cache directory, is
    treated as an empty table.

  ### Returns

  * A positive integer rank, or `nil` for unknown words and for a
    `word` that is not a valid UTF-8 string.

  ### Examples

      iex> Text.WordFreq.rank("you")
      1

      iex> Text.WordFreq.rank("definitely_not_a_real_word_xyz")
      nil

  """
  @spec rank(String.t(), keyword()) :: pos_integer() | nil
  def rank(word, options \\ []) do
    case word_entry(word, options) do
      {:ok, {_count, rank}, _table} -> rank
      :error -> nil
    end
  end

  @doc """
  Returns the top `n` most frequent words in the language.

  ### Arguments

  * `n` is the number of entries to return.

  ### Options

  * `:language` is the language. The default is `:en`. A language
    with no frequency table, bundled or in the cache directory, is
    treated as an empty table.

  ### Returns

  * A list of `{word, count}` tuples, ordered by descending count.
    `[]` when `n` is not a positive integer.

  ### Examples

      iex> [{first, _} | _] = Text.WordFreq.top(5)
      iex> first
      "you"

  """
  @spec top(pos_integer(), keyword()) :: [{String.t(), pos_integer()}]
  def top(n, options \\ [])

  def top(n, options) when is_integer(n) and n > 0 do
    case table(options) do
      {:ok, %Table{meta: %{size: size}} = table} when size > 0 ->
        for rank <- 1..min(n, size) do
          Cache.get(table, :ranked, rank, nil)
        end

      _empty_or_none ->
        []
    end
  end

  def top(_n, _options) do
    []
  end

  @doc """
  Returns the size of the loaded vocabulary for a language.

  ### Arguments

  * No positional arguments.

  ### Options

  * `:language` is the language. The default is `:en`. A language
    with no frequency table, bundled or in the cache directory, is
    treated as an empty table.

  ### Returns

  * The number of distinct words in the loaded frequency table, or
    `0` for a language with no table.

  ### Example

      iex> Text.WordFreq.vocabulary_size() > 1000
      true

  """
  @spec vocabulary_size(keyword()) :: non_neg_integer()
  def vocabulary_size(options \\ []) do
    case table(options) do
      {:ok, %Table{meta: %{size: size}}} -> size
      :error -> 0
    end
  end

  # A function returning the count of a lower-case word in the table
  # for the `:language` in `options`, resolved once so that a caller
  # making many lookups (`Text.Spell`) does not resolve the table for
  # each.
  @doc false
  @spec counter(keyword()) :: (String.t() -> non_neg_integer())
  def counter(options) do
    case table(options) do
      {:ok, table} -> &table_count(table, &1)
      :error -> fn _word -> 0 end
    end
  end

  defp table_count(table, word) do
    case Cache.get(table, :words, word, nil) do
      {count, _rank} -> count
      nil -> 0
    end
  end

  @doc """
  Pre-loads a frequency table for a language.

  Calling this is **optional** when the file already lives in the
  cache directory under `<lang>.tsv` — the first lookup will pick
  it up automatically. Use this to warm the cache during application
  startup or to register a custom dictionary under a name of your
  choosing.

  ### Forms

      load_language(language)
      load_language(language, tsv_path)

  Without an explicit path, the file is resolved through `Text.Data`
  (the cache directory is consulted; no canonical URL is configured
  for `:wordfreq`, so download is not attempted).

  ### Arguments

  * `language` is an atom, string, or `Localize.LanguageTag`.

  * `tsv_path` is an optional path to a TSV file with
    `word<TAB>count` entries.

  ### Returns

  * `:ok` on success, or

  * `{:error, exception}` when no table is found for `language`, or
    `tsv_path` cannot be read. Lines that are not `word<TAB>count`
    with a valid UTF-8 word are skipped. With a `tsv_path`, also when
    `Text.Cache` is not running, since there is then nowhere to keep
    the table under its name.

  ### Examples

  ```elixir
  Text.WordFreq.load_language(:pl)
  #=> :ok

  Text.WordFreq.load_language(:pl, "/path/to/pl.tsv")
  #=> :ok
  ```

  """
  @spec load_language(atom() | String.t() | struct()) :: :ok | {:error, Exception.t()}
  def load_language(language) do
    with {:ok, data} <- fetch_and_parse_key(lang_key(language)) do
      _table = Cache.store(__MODULE__, lang_key(language), data)
      :ok
    end
  end

  @doc """
  Loads a word-frequency table for a language from a file.

  The form of `load_language/1` that takes a path; see it for the
  file format.

  ### Arguments

  * `language` is an atom, string, or `Localize.LanguageTag`.

  * `tsv_path` is the path to a TSV file.

  ### Returns

  * As for `load_language/1`.

  ### Example

  ```elixir
  Text.WordFreq.load_language(:nl, "/path/to/nl.tsv")
  #=> :ok
  ```

  """
  @spec load_language(atom() | String.t() | struct(), Path.t()) :: :ok | {:error, Exception.t()}
  def load_language(language, tsv_path) do
    with {:ok, data} <- read_table(tsv_path),
         :ok <- Cache.require_running() do
      _table = Cache.store(__MODULE__, {:named, language}, data)
      :ok
    end
  end

  # The `{count, rank}` of a word, and the table it is in.
  defp word_entry(word, options) do
    if Text.Options.string?(word) do
      entry_in_table(String.downcase(word), table(options))
    else
      :error
    end
  end

  defp entry_in_table(word, {:ok, table}) do
    entry = Cache.get(table, :words, word, nil)

    if is_nil(entry) do
      :error
    else
      {:ok, entry, table}
    end
  end

  defp entry_in_table(_word, :error) do
    :error
  end

  defp table(options) do
    options
    |> Text.Options.keyword()
    |> Text.Options.language()
    |> data_for()
  end

  # A table registered under the language as given (`load_language/2`)
  # wins; otherwise the table for its language code, loaded on first use.
  defp data_for(input) do
    case Cache.cached(__MODULE__, {:named, input}) do
      {:ok, table} -> {:ok, table}
      :error -> data_for_key(lang_key(input))
    end
  end

  defp data_for_key(key) do
    Cache.table(__MODULE__, key, fn -> load_for_key(key) end)
  end

  # Bundled tables are read from `priv/` and parsed on first use,
  # then kept in `Text.Cache`. Compile-time embedding is deliberately avoided here:
  # seven 30,000-entry maps as compile-time literals balloon the
  # BEAM file to ~15 MB and slow Dialyzer / OTP load times
  # significantly. First-call parsing is a one-shot ~30 ms.
  defp load_for_key(lang_key) do
    if lang_key in @bundled_langs do
      :text
      |> :code.priv_dir()
      |> Path.join("wordfreq/#{lang_key}.tsv")
      |> read_table()
    else
      fetch_and_parse_key(lang_key)
    end
  end

  defp fetch_and_parse_key(lang_key) do
    with {:ok, path} <- Data.fetch(:wordfreq, "#{lang_key}.tsv") do
      read_table(path)
    end
  end

  defp read_table(path) when is_binary(path) do
    case File.read(path) do
      {:ok, content} ->
        {:ok, parse_tsv(content)}

      {:error, reason} ->
        {:error, File.Error.exception(reason: reason, action: "read file", path: path)}
    end
  end

  defp read_table(path) do
    {:error, ArgumentError.exception("expected a file path, got: #{inspect(path)}")}
  end

  defp lang_key(input) do
    input
    |> Text.Language.normalize()
    |> Atom.to_string()
  end

  defp parse_tsv(content) do
    entries =
      content
      |> String.split("\n", trim: true)
      |> Enum.map(&parse_line/1)
      |> Enum.reject(&is_nil/1)

    # A word listed twice keeps its last count. Words with equal counts
    # keep their order in the file.
    ranked =
      entries
      |> Enum.reverse()
      |> Enum.uniq_by(fn {word, _count} -> word end)
      |> Enum.reverse()
      |> Enum.sort_by(fn {_word, count} -> -count end)
      |> Enum.with_index(1)

    total = Enum.reduce(ranked, 0, fn {{_word, count}, _rank}, acc -> acc + count end)

    %{
      maps: %{
        words: Map.new(ranked, fn {{word, count}, rank} -> {word, {count, rank}} end),
        ranked: Map.new(ranked, fn {entry, rank} -> {rank, entry} end)
      },
      meta: %{total: total, size: length(ranked)}
    }
  end

  defp parse_line(line) do
    case String.split(line, "\t", parts: 2) do
      [word, count_string] -> parse_entry(word, count_string)
      _other -> nil
    end
  end

  defp parse_entry(word, count_string) do
    if String.valid?(word) do
      parse_count(String.downcase(word), Integer.parse(count_string))
    else
      nil
    end
  end

  defp parse_count(word, {count, _rest}) when count >= 0 do
    {word, count}
  end

  defp parse_count(_word, _other) do
    nil
  end
end
