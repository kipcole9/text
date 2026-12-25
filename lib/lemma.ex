defmodule Text.Lemma do
  @moduledoc """
  Dictionary-driven lemmatization.

  Reduces an inflected word to its dictionary form (the *lemma*).
  Examples: `running → run`, `mice → mouse`, `cats → cat`.

  This module follows the same approach as Python's
  [`simplemma`](https://github.com/adbar/simplemma): a flat
  inflected-form-to-lemma lookup table per language. No POS tagging,
  no morphological analysis — just a dictionary. Coverage is broad
  for common vocabulary and unhelpful for rare or technical terms.

  ### Bundled and on-demand language packs

  English is bundled at compile time and loaded with zero I/O. The
  other lemma dictionaries published by Michal Boleslav Měchura's
  [`lemmatization-lists`](https://github.com/michmech/lemmatization-lists)
  project (Open Database License) are large enough that bundling
  them all would push the package over hex's size limit, so they
  are **not** shipped with the package and are instead loaded on
  demand via `Text.Data`. Available upstream:

  * Western European: `de`, `es`, `fr`, `it`, `pt`, `ca`, `gl`, `ast`

  * Northern European: `sv`, `et`

  * Central / Eastern European: `cs`, `sk`, `sl`, `bg`, `ro`, `ru`,
    `uk`, `hu`

  * Celtic: `ga`, `gd`, `cy`, `gv`

  * Other: `fa`

  No `nl` (Dutch) file exists upstream — register a third-party
  Dutch dictionary via `load_language/2` if you need it.

  Three ways to make a non-English pack available:

  * Run `mix text.download_lemma_data <lang> [...]` once. This
    fetches the upstream files and places them in the configured
    `Text.Data` cache so subsequent lookups are zero-network. Set
    `data_dir:` in app config if you want them written somewhere
    other than `~/.cache/text/lemma/`.

  * Set `config :text, auto_download_lemma_data: true` and let the
    first lookup for an uncached language fetch from upstream
    automatically. Without that flag, an uncached language has no
    lemmas, so words are returned unchanged, and `load_language/1`
    returns an error explaining the situation.

  * Drop the `lemmatization-<lang>.txt` file into the configured
    cache directory yourself, or call `load_language/2` with an
    explicit path.

  ### Language input shapes

  The `:language` option accepts an atom (`:de`), a string (`"de"`,
  `"de-CH"`), or a `Localize.LanguageTag` struct. The base language
  subtag is used to pick the upstream file.

  Lookup is case-insensitive on the input; the returned lemma uses
  the casing of the dictionary entry. Unknown words are returned
  unchanged.

  ### Invalid input

  Text that is not a valid UTF-8 string lemmatizes to `""` and is not
  `known?/2`. Unknown options, and options with an invalid value, are
  ignored and the default applies.

  """

  alias Text.Cache
  alias Text.Data

  @data_path "priv/lemma/lemmatization-en.txt"
  @external_resource @data_path

  @lemma_url_base "https://raw.githubusercontent.com/michmech/lemmatization-lists/master/"

  @doc """
  Returns the lemma of a single word.

  ### Arguments

  * `word` is a string. Lookup is case-insensitive.

  ### Options

  * `:language` is the language. Default `:en`. Accepts an atom, a
    string, or a `Localize.LanguageTag`.

  ### Returns

  * The lemma if known, otherwise the input unchanged. `""` when
    `word` is not a valid UTF-8 string.

  ### Examples

      iex> Text.Lemma.lemmatize("running")
      "run"

      iex> Text.Lemma.lemmatize("mice")
      "mouse"

      iex> Text.Lemma.lemmatize("xyznotaword")
      "xyznotaword"

  """
  @spec lemmatize(String.t(), keyword()) :: String.t()
  def lemmatize(word, options \\ []) do
    if Text.Options.string?(word) do
      lookup(table(options), String.downcase(word), word)
    else
      ""
    end
  end

  @doc """
  Lemmatizes every word in a string.

  ### Arguments

  * `text` is a string of zero or more words.

  ### Options

  * `:language` is the language. Default `:en`.

  ### Returns

  * A string with each word replaced by its lemma. Whitespace and
    surrounding punctuation are preserved as-is. `""` when `text` is
    not a valid UTF-8 string.

  ### Example

      iex> Text.Lemma.lemmatize_text("the cats are running")
      "the cat be run"

  """
  @spec lemmatize_text(String.t(), keyword()) :: String.t()
  def lemmatize_text(text, options \\ []) do
    if Text.Options.string?(text) do
      table = table(options)

      Regex.replace(~r/[\p{L}'-]+/u, text, fn match ->
        lookup(table, String.downcase(match), match)
      end)
    else
      ""
    end
  end

  @doc """
  Returns true if a word has a known lemma in the dictionary.

  ### Arguments

  * `word` is a string.

  ### Options

  * `:language` is the language. Default `:en`.

  ### Returns

  * `true` if the word appears as an inflected form in the
    dictionary, `false` otherwise. A word that *is* its own lemma
    only returns true if it also appears as an inflected form
    (e.g. `runs` is a form of `run`; `run` itself may not be a key).
    `false` when `word` is not a valid UTF-8 string.

  ### Examples

      iex> Text.Lemma.known?("running")
      true

      iex> Text.Lemma.known?("xyznotaword")
      false

  """
  @spec known?(String.t(), keyword()) :: boolean()
  def known?(word, options \\ []) do
    Text.Options.string?(word) and
      not is_nil(lookup(table(options), String.downcase(word), nil))
  end

  @doc """
  Pre-loads a lemma dictionary for a language.

  Calling this is **optional**. The first lookup for a given
  language already triggers the same load (and, if enabled, the
  download). Use this to warm the cache during application startup
  or to register a custom dictionary under a name of your choosing.

  ### Forms

      load_language(language)
      load_language(language, tsv_path)

  Without an explicit path, the upstream URL is derived from the
  language input and the file is fetched via `Text.Data` (auto-download
  must be enabled for the network fetch to occur).

  ### Arguments

  * `language` is an atom, string, or `Localize.LanguageTag`.

  * `tsv_path` is an optional path to a TSV file with
    `lemma<TAB>form` entries.

  ### Returns

  * `:ok` on success, or

  * `{:error, exception}` when no dictionary is found for `language`,
    or `tsv_path` cannot be read. Lines that are not `lemma<TAB>form`
    of valid UTF-8 strings are skipped. With a `tsv_path`, also when
    `Text.Cache` is not running, since there is then nowhere to keep
    the dictionary under its name.

  ### Examples

  ```elixir
  Text.Lemma.load_language(:de)
  #=> :ok

  Text.Lemma.load_language(:nl, "/path/to/lemmatization-nl.txt")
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
  Loads a lemma dictionary for a language from a file.

  The form of `load_language/1` that takes a path; see it for the
  file format.

  ### Arguments

  * `language` is an atom, string, or `Localize.LanguageTag`.

  * `tsv_path` is the path to a TSV file.

  ### Returns

  * As for `load_language/1`.

  ### Example

  ```elixir
  Text.Lemma.load_language(:nl, "/path/to/lemmatization-nl.txt")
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

  # The dictionary for the `:language` in `options`, or `:error` when
  # the language has none.
  defp table(options) do
    options
    |> Text.Options.keyword()
    |> Text.Options.language()
    |> data_for()
  end

  defp lookup({:ok, table}, form, default) do
    Cache.get(table, :forms, form, default)
  end

  defp lookup(:error, _form, default) do
    default
  end

  # A dictionary registered under the language as given
  # (`load_language/2`) wins; otherwise the one for its language code,
  # loaded on first use.
  defp data_for(input) do
    case Cache.cached(__MODULE__, {:named, input}) do
      {:ok, table} -> {:ok, table}
      :error -> data_for_key(lang_key(input))
    end
  end

  defp data_for_key(key) do
    Cache.table(__MODULE__, key, fn -> load_for_key(key) end)
  end

  defp load_for_key("en") do
    :text
    |> :code.priv_dir()
    |> Path.join(Path.relative_to(@data_path, "priv"))
    |> read_table()
  end

  defp load_for_key(lang_key) do
    fetch_and_parse_key(lang_key)
  end

  defp fetch_and_parse_key(lang_key) do
    filename = "lemmatization-#{lang_key}.txt"
    url = @lemma_url_base <> filename

    with {:ok, path} <- Data.fetch(:lemma, filename, url: url) do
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
    forms =
      content
      |> String.replace_prefix("﻿", "")
      |> String.split(~r/\r?\n/, trim: true)
      |> Enum.reduce(%{}, &put_entry/2)

    %{maps: %{forms: forms}, meta: %{}}
  end

  defp put_entry(line, forms) do
    case String.split(line, "\t", parts: 2) do
      [lemma, form] -> put_form(forms, lemma, form)
      _other -> forms
    end
  end

  defp put_form(forms, lemma, form) do
    if String.valid?(lemma) and String.valid?(form) do
      Map.put(forms, String.downcase(form), lemma)
    else
      forms
    end
  end
end
