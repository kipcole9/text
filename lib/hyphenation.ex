defmodule Text.Hyphenation do
  # The longest word, in codepoints of its composed form, that is
  # hyphenated; see "Long words" below. A 128-codepoint word takes a few
  # milliseconds.
  @max_word_length 128

  # No codepoint takes more than 12 bytes when decomposed, so a word with
  # more than this for each of its codepoints is too long whatever its
  # form, and is not worth normalizing.
  @max_decomposed_bytes 12

  @moduledoc """
  Hyphenation via Liang's algorithm with TeX hyphenation patterns.

  Returns the legal hyphenation points for a word — the positions
  where a soft hyphen could be inserted for line-breaking, and where
  a syllable boundary lies. This is the engine that backs both
  hyphenation (`hyphenate/2`) and pattern-based syllable counting
  (`count/2`). To wrap text with hyphenation, use `Text.Wrap`.

  ### Bundled and on-demand language packs

  Seven hyph-utf8 packs are bundled and loaded at compile time, so
  the common European-language paths are zero-I/O:

  * `en-us` — American English (~5,000 patterns plus DEK's exception list)

  * `de-1996` — German (modern spelling)

  * `fr` — French

  * `es` — Spanish

  * `it` — Italian

  * `nl` — Dutch

  * `pt` — Portuguese

  Every other hyph-utf8 language pack (Russian, Hindi, and ~75
  others) can be loaded on demand from the
  [hyph-utf8](https://github.com/hyphenation/tex-hyphen) upstream.

  On-demand loading goes through `Text.Data`, which means:

  * Loaded language packs are cached under `:data_dir`
    (default `~/.cache/text/hyphenation/`), and their patterns are
    kept in `Text.Cache`, so subsequent calls do no I/O.

  * Auto-download from upstream is **opt-in**, gated by
    `config :text, auto_download_hyphenation_data: true`. Without
    that flag the package never reaches out to the network — an
    unbundled language that is not in the cache has no patterns, so
    its words have no break points, and `load_language/1` returns an
    error explaining the situation.

  * If you would rather populate the cache manually, drop the
    `hyph-<tag>.tex` file from upstream into the configured
    `:data_dir`/`hyphenation/` directory and it will be picked up
    without any download.

  Bundled files live in `priv/hyphenation/`. Each `.tex` file ships
  under its upstream license: `de-1996`, `es`, `fr`, `it` and `nl`
  are MIT, `pt` is BSD 3-Clause, and `en-us` has its own permissive
  notice. The licenses (and original copyright notices) are preserved
  verbatim in the headers of each file, and listed in `LICENSE.md`.

  ### Language input shapes

  Every option that takes a `:language` accepts:

  * an atom (`:fr`, `:"de-1996"`),

  * a string (`"fr"`, `"en-GB"`, `"de-CH"`),

  * or a `Localize.LanguageTag` struct (when the optional
    [`localize`](https://hex.pm/packages/localize) dependency is
    loaded). The `:language` and `:territory` fields are used to
    derive the upstream file tag.

  The mapping prefers the most common variant when the input is
  ambiguous: `:en` resolves to `en-us`, `:de` to the modern
  spelling `de-1996`, `:el` to monotonic Greek, etc. Pass an
  explicit BCP-47 tag (`"en-GB"`, `"de-CH"`, `"de-1901"`) to
  override.

  ### Left and right minima

  TeX hyphenation patterns are designed with minimum gaps at the
  start and end of a word — `\\lefthyphenmin` and `\\righthyphenmin`.
  The American English file recommends `left: 2`, `right: 3`. The
  recommended values are read from the upstream `.tex` file's
  header (those for typesetting) when available, and applied as defaults in `hyphenate/2`,
  `points/2`, and `count/2`. They can be overridden per-call via
  the `:left_min` and `:right_min` options.

  ### Characters and normalization

  Break points and the left and right minima count characters as a
  reader sees them (graphemes), so an accented letter is one character
  whether it is stored composed or as a letter and a combining mark,
  and a break never separates a letter from its marks. A word has the
  same break points in every Unicode normalization form, and
  `hyphenate/2` keeps the form it is given.

  Graphemes are those of `Unicode.String.split/2`, which follow the
  Unicode rules on every OTP release. `String.graphemes/1` differs for
  some Indic scripts: it joins the two consonants of a Tamil pair, which
  a line break may separate.

  ### Long words and invalid input

  Liang's algorithm is worse than linear in the length of a word, so
  a word longer than #{@max_word_length} characters has no break
  points: `hyphenate/2` returns it unchanged. A `word` that is not a
  valid UTF-8 string has no break points either, and hyphenates to
  `""`. Unknown options, and options with an invalid value, are
  ignored and the default applies.

  """

  alias Text.Cache
  alias Text.Cache.Table
  alias Text.Data
  alias Text.Hyphenation.Parser

  # Tag → {default_left, default_right} for the bundled language packs.
  # Each entry's `priv/hyphenation/hyph-<tag>.tex` is read at compile time
  # and embedded into a single tag-keyed lookup; first call resolves to
  # data with zero I/O. The minima follow each pattern file's own header.
  @bundled_tags ~w(en-us de-1996 fr es it nl pt)

  for tag <- @bundled_tags do
    @external_resource "priv/hyphenation/hyph-#{tag}.tex"
  end

  @bundled (for tag <- @bundled_tags, into: %{} do
              path = "priv/hyphenation/hyph-#{tag}.tex"
              content = File.read!(path)
              {patterns, exceptions} = Parser.parse_tex(content)
              {left_min, right_min} = Parser.parse_minima(content)
              {tag, {patterns, exceptions, left_min, right_min}}
            end)

  @hyph_url_base "https://raw.githubusercontent.com/hyphenation/tex-hyphen/master/hyph-utf8/tex/generic/hyph-utf8/patterns/tex/"

  # BCP-47 → hyph-utf8 file tag. Covers cases where the bare language
  # code or an obvious BCP-47 form needs a regional/script-specific file.
  # Anything not in this map falls through to the language code itself.
  @hyphenation_tags %{
    "en" => "en-us",
    "en-us" => "en-us",
    "en-gb" => "en-gb",
    "de" => "de-1996",
    "de-de" => "de-1996",
    "de-at" => "de-1996",
    "de-ch" => "de-ch-1901",
    "de-1901" => "de-1901",
    "de-1996" => "de-1996",
    "el" => "el-monoton",
    "el-monoton" => "el-monoton",
    "el-polyton" => "el-polyton",
    "fi-x-school" => "fi-x-school",
    "grc-x-ibycus" => "grc-x-ibycus",
    "la-x-classic" => "la-x-classic",
    "la-x-liturgic" => "la-x-liturgic",
    "mn" => "mn-cyrl",
    "mn-cyrl" => "mn-cyrl",
    "mn-cyrl-x-lmc" => "mn-cyrl-x-lmc",
    "mul-ethi" => "mul-ethi",
    "sh" => "sh-latn",
    "sh-cyrl" => "sh-cyrl",
    "sh-latn" => "sh-latn",
    "sr" => "sr-cyrl",
    "sr-cyrl" => "sr-cyrl",
    "zh" => "zh-latn-pinyin",
    "zh-latn-pinyin" => "zh-latn-pinyin"
  }

  @doc """
  Returns the list of valid hyphenation points within a word.

  A hyphenation point is the number of characters (graphemes) from the
  start of the word at which a hyphen is permitted. For example, the
  points of `"hyphenation"` are `[2, 6]`, indicating the breaks
  `hy-phen-ation` (two characters from the left is the first break, and
  so on).

  ### Arguments

  * `word` is a single word as a string. Surrounding punctuation is
    not stripped — pass tokens that have already been split.

  ### Options

  * `:language` is the hyphenation language. The default is `:en`
    (American English). See the module documentation for the bundled
    languages and how others are loaded.

  * `:left_min` is the minimum number of characters at the start of
    the word before the first allowed break. Default is the
    language's recommended value (`2` for English).

  * `:right_min` is the minimum number of characters at the end of
    the word after the last allowed break. Default is the
    language's recommended value (`3` for English).

  ### Returns

  * A list of integer hyphenation points, in ascending order. An
    empty list means no legal break points exist (very short words,
    words below the left/right minima, words longer than
    #{@max_word_length} characters, a language with no patterns, or a
    `word` that is not a valid UTF-8 string).

  ### Examples

      iex> Text.Hyphenation.points("hyphenation")
      [2, 6]

      iex> Text.Hyphenation.points("computer")
      [3]

      iex> Text.Hyphenation.points("a")
      []

  """
  @spec points(String.t(), keyword()) :: [pos_integer()]
  def points(word, options \\ []) do
    word_points(word, Text.Options.keyword(options), nil)
  end

  # `minimum` replaces the language's left and right minima as the
  # default, as `count/2` does with `1`.
  defp word_points(word, options, minimum) do
    if Text.Options.string?(word) and short_enough?(word) do
      language = Text.Options.language(options)
      language_points(word, data_for(language), options, minimum)
    else
      []
    end
  end

  defp language_points(word, {:ok, %Table{meta: meta} = table}, options, minimum) do
    %{left_min: default_left, right_min: default_right} = meta
    left_min = Text.Options.get(options, :left_min, minimum || default_left, &minimum?/1)
    right_min = Text.Options.get(options, :right_min, minimum || default_right, &minimum?/1)

    # The patterns are composed, so the word must be too.
    composed =
      word
      |> String.downcase()
      |> String.normalize(:nfc)

    word_len =
      composed
      |> Parser.graphemes()
      |> length()

    composed
    |> raw_points(table)
    |> Enum.filter(fn p -> p >= left_min and p <= word_len - right_min end)
  end

  defp language_points(_word, :error, _options, _minimum) do
    []
  end

  defp raw_points(word, table) do
    exception_points = Cache.get(table, :exceptions, word, nil)

    if is_nil(exception_points) do
      word
      |> compute_points(table)
      |> grapheme_points(word)
    else
      exception_points
    end
  end

  # Patterns match codepoints, and points count graphemes. A point inside
  # a grapheme would separate a letter from its marks, so it is dropped.
  defp grapheme_points([], _word) do
    []
  end

  defp grapheme_points(codepoint_points, word) do
    grapheme_index =
      word
      |> Parser.graphemes()
      |> Enum.scan(0, fn grapheme, position -> position + codepoint_count(grapheme) end)
      |> Enum.with_index(1)
      |> Map.new()

    Enum.flat_map(codepoint_points, fn point ->
      grapheme_index
      |> Map.get(point)
      |> List.wrap()
    end)
  end

  # The composed form is measured, so that the limit is the same for
  # every form of a word.
  defp short_enough?(word) do
    byte_size(word) <= @max_word_length * @max_decomposed_bytes and
      composed_length(word) <= @max_word_length
  end

  defp composed_length(word) do
    word
    |> String.normalize(:nfc)
    |> codepoint_count()
  end

  defp codepoint_count(string) do
    string
    |> String.to_charlist()
    |> length()
  end

  defp minimum?(value) do
    is_integer(value) and value >= 0
  end

  @doc """
  Inserts soft hyphens at every legal break point in a word.

  ### Arguments

  * `word` is a single word as a string.

  ### Options

  * `:hyphen` is the string inserted at each break point. Default is
    `"-"`. For typesetting use, `"\\u00AD"` (soft hyphen) is common.

  * `:language`, `:left_min`, `:right_min` — see `points/2`.

  ### Returns

  * The word with the hyphen string inserted at every break point,
    or unchanged when it has none. `""` when `word` is not a valid
    UTF-8 string.

  ### Examples

      iex> Text.Hyphenation.hyphenate("hyphenation")
      "hy-phen-ation"

      iex> Text.Hyphenation.hyphenate("computer", hyphen: "·", right_min: 1)
      "com·put·er"

  """
  @spec hyphenate(String.t(), keyword()) :: String.t()
  def hyphenate(word, options \\ []) do
    if Text.Options.string?(word) do
      options = Text.Options.keyword(options)
      hyphen = Text.Options.get(options, :hyphen, "-", &Text.Options.string?/1)
      insert_hyphens(word, word_points(word, options, nil), hyphen)
    else
      ""
    end
  end

  @doc """
  Returns the number of syllables in a word, using hyphenation
  pattern boundaries as a proxy for syllable boundaries.

  This is more accurate than the heuristic in `Text.Syllable.count/2`
  for words that match the bundled patterns, but the two
  occasionally disagree on edge cases. For readability metrics, use
  `Text.Syllable`. For typographic syllable count, prefer this.

  ### Arguments

  * `word` is a single word as a string.

  ### Options

  * `:language`, `:left_min`, `:right_min` — see `points/2`.

  ### Returns

  * A positive integer: the number of break points plus one. `0`
    when `word` is not a valid UTF-8 string.

  ### Examples

      iex> Text.Hyphenation.count("hyphenation")
      3

      iex> Text.Hyphenation.count("cat")
      1

  """
  @spec count(String.t(), keyword()) :: non_neg_integer()
  def count(word, options \\ []) do
    if Text.Options.string?(word) do
      length(word_points(word, Text.Options.keyword(options), 1)) + 1
    else
      0
    end
  end

  @doc """
  Pre-loads a hyphenation pattern file for a language.

  Calling this is **optional**. The first call to `points/2`,
  `hyphenate/2`, or `count/2` for a given language already loads
  (and if necessary downloads) the pattern file via `Text.Data` —
  `load_language/1,2,3` is a way to warm the cache up front (e.g.
  during application startup) so the first user-facing call has
  no latency, or to register a custom pattern file under a name of
  your choosing.

  ### Forms

      load_language(language)
      load_language(language, options)
      load_language(language, tex_path)
      load_language(language, tex_path, options)

  Without an explicit `tex_path`, the upstream URL is derived from
  the language input and the file is fetched via `Text.Data` (see
  the moduledoc — auto-download must be enabled for the network
  fetch to occur).

  With an explicit `tex_path`, that file is read directly and
  registered under `language`.

  A pattern file may include another, as those for Norwegian Bokmål and
  Nynorsk include `hyph-no.tex`. It is found the same way: through
  `Text.Data`, or beside `tex_path`.

  ### Arguments

  * `language` is an atom identifying the language (e.g. `:de`,
    `:"de-ch"`, `:my_custom_language`).

  * `tex_path` is an optional path to a TeX hyphenation pattern
    file. When omitted, the file is resolved through `Text.Data`.

  ### Options

  * `:left_min` is the minimum left hyphenation distance for the
    language. Default is parsed from the file's header, falling
    back to `2`.

  * `:right_min` is the minimum right hyphenation distance for the
    language. Default is parsed from the file's header, falling
    back to `2`.

  ### Returns

  * `:ok` on success, or

  * `{:error, exception}` when `language` is not an atom, no pattern
    file is found for it, or the file, or one it includes, cannot be read
    or is not valid UTF-8. With a `tex_path` or options, also when `Text.Cache` is not
    running, since there is then nowhere to keep the patterns.

  ### Examples

  ```elixir
  Text.Hyphenation.load_language(:ru)
  #=> :ok

  Text.Hyphenation.load_language(:ru, left_min: 2, right_min: 2)
  #=> :ok

  Text.Hyphenation.load_language(:my_custom, "/path/to/hyph-my-custom.tex")
  #=> :ok

  Text.Hyphenation.load_language(:my_custom, "/path/to/hyph-my-custom.tex", left_min: 1)
  #=> :ok
  ```

  """
  @spec load_language(atom()) :: :ok | {:error, Exception.t()}
  def load_language(language) do
    load_language_auto(language, [])
  end

  @doc """
  Loads the hyphenation patterns for a language from a file, or with options.

  The form of `load_language/1` that takes a path or options; see it for the
  file format.

  ### Arguments

  * `language` is an atom identifying the language.

  * `tex_path` is the path to a TeX pattern file. A keyword list of
    options may be given in its place.

  ### Options

  * `:left_min` and `:right_min`, as for `load_language/1`.

  ### Returns

  * As for `load_language/1`.

  ### Example

  ```elixir
  Text.Hyphenation.load_language(:my_custom, "/path/to/hyph-my-custom.tex")
  #=> :ok
  ```

  """
  @spec load_language(atom(), keyword() | Path.t()) :: :ok | {:error, Exception.t()}
  def load_language(language, options) when is_list(options) do
    load_language_auto(language, options)
  end

  def load_language(language, tex_path) do
    load_language_from_path(language, tex_path, [])
  end

  @doc """
  Loads the hyphenation patterns for a language from a file.

  The form of `load_language/1` that takes a path and options; see it for the
  file format.

  ### Arguments

  * `language` is an atom identifying the language.

  * `tex_path` is the path to a TeX pattern file.

  * `options` is a keyword list of options.

  ### Options

  * `:left_min` and `:right_min`, as for `load_language/1`.

  ### Returns

  * As for `load_language/1`.

  ### Example

  ```elixir
  Text.Hyphenation.load_language(:my_custom, "/path/to/hyph-my-custom.tex", left_min: 1)
  #=> :ok
  ```

  """
  @spec load_language(atom(), Path.t(), keyword()) :: :ok | {:error, Exception.t()}
  def load_language(language, tex_path, options) do
    load_language_from_path(language, tex_path, options)
  end

  defp load_language_auto(language, options) when is_atom(language) do
    hyph_tag = resolve_hyph_tag(language)

    with {:ok, data} <- fetch_and_parse(hyph_tag, options),
         :ok <- require_cache(options) do
      _table = Cache.store(__MODULE__, hyph_tag, data)
      :ok
    end
  end

  defp load_language_auto(language, _options) do
    {:error, not_a_language(language)}
  end

  defp load_language_from_path(language, tex_path, options) when is_atom(language) do
    with {:ok, content} <- read_file(tex_path),
         {:ok, included} <- read_included(content, &read_beside(tex_path, &1)),
         {:ok, data} <- parse_data(content, included, options),
         :ok <- Cache.require_running() do
      _table = Cache.store(__MODULE__, {:named, language}, data)
      :ok
    end
  end

  defp load_language_from_path(language, _tex_path, _options) do
    {:error, not_a_language(language)}
  end

  # Patterns loaded with their own minima are lost without the cache;
  # patterns loaded as they are would be loaded the same way on use.
  defp require_cache([]) do
    :ok
  end

  defp require_cache(_options) do
    Cache.require_running()
  end

  defp not_a_language(language) do
    ArgumentError.exception("expected the language to be an atom, got: #{inspect(language)}")
  end

  # Patterns registered under the language as given (`load_language/2,3`)
  # win, then patterns loaded for its tag with `load_language/1,2`, then
  # the bundled patterns, then a pattern file loaded on first use.
  defp data_for(input) do
    case Cache.cached(__MODULE__, {:named, input}) do
      {:ok, table} -> {:ok, table}
      :error -> data_for_tag(resolve_hyph_tag(input))
    end
  end

  defp data_for_tag(hyph_tag) do
    case Cache.cached(__MODULE__, hyph_tag) do
      {:ok, table} -> {:ok, table}
      :error -> bundled_or_loaded(hyph_tag)
    end
  end

  defp bundled_or_loaded(hyph_tag) do
    case Map.fetch(@bundled, hyph_tag) do
      {:ok, {patterns, exceptions, left_min, right_min}} ->
        {:ok,
         %Table{
           data: %{patterns: patterns, exceptions: exceptions},
           meta: %{left_min: left_min, right_min: right_min}
         }}

      :error ->
        Cache.table(__MODULE__, hyph_tag, fn -> fetch_and_parse(hyph_tag, []) end)
    end
  end

  defp fetch_and_parse(hyph_tag, options) do
    with {:ok, content} <- fetch_file("hyph-#{hyph_tag}.tex"),
         {:ok, included} <- read_included(content, &fetch_file/1) do
      parse_data(content, included, options)
    end
  end

  defp fetch_file(filename) do
    with {:ok, path} <- Data.fetch(:hyphenation, filename, url: @hyph_url_base <> filename) do
      read_file(path)
    end
  end

  defp read_beside(path, filename) do
    path
    |> Path.dirname()
    |> Path.join(filename)
    |> read_file()
  end

  # The contents of the files that a pattern file includes. No upstream
  # file includes one that includes another.
  defp read_included(content, read) do
    content
    |> Parser.includes()
    |> Enum.reduce_while({:ok, []}, fn filename, {:ok, contents} ->
      case read.(filename) do
        {:ok, included} -> {:cont, {:ok, [included | contents]}}
        {:error, exception} -> {:halt, {:error, exception}}
      end
    end)
  end

  defp read_file(path) when is_binary(path) do
    case File.read(path) do
      {:ok, content} ->
        {:ok, content}

      {:error, reason} ->
        {:error, File.Error.exception(reason: reason, action: "read file", path: path)}
    end
  end

  defp read_file(path) do
    {:error, ArgumentError.exception("expected a file path, got: #{inspect(path)}")}
  end

  # The minima are those of the file itself, not of one it includes.
  defp parse_data(content, included, options) do
    source = Enum.join(included ++ [content], "\n")

    if String.valid?(source) do
      options = Text.Options.keyword(options)
      {patterns, exceptions} = Parser.parse_tex(source)
      {header_left, header_right} = Parser.parse_minima(content)
      left_min = Text.Options.get(options, :left_min, header_left, &minimum?/1)
      right_min = Text.Options.get(options, :right_min, header_right, &minimum?/1)

      {:ok,
       %{
         maps: %{patterns: patterns, exceptions: exceptions},
         meta: %{left_min: left_min, right_min: right_min}
       }}
    else
      {:error, ArgumentError.exception("the hyphenation pattern file is not valid UTF-8")}
    end
  end

  defp resolve_hyph_tag(input) do
    bcp47 =
      input
      |> locale_string()
      |> String.downcase()
      |> String.replace("_", "-")

    tag = Map.get(@hyphenation_tags, bcp47)

    if is_nil(tag) do
      # Try the language part alone (e.g. "fr-CA" → "fr").
      lang_only =
        bcp47
        |> String.split("-")
        |> hd()

      Map.get(@hyphenation_tags, lang_only, lang_only)
    else
      tag
    end
  end

  defp locale_string(input) do
    locale = Text.Language.to_locale_string(input)

    if Text.Options.string?(locale) do
      locale
    else
      "und"
    end
  end

  # Liang's algorithm: gather pattern priorities at every gap inside
  # the dotted word, then return the positions, in codepoints, where the
  # maximum priority is odd.
  defp compute_points(word, table) do
    dotted = "." <> word <> "."
    chars = String.to_charlist(dotted)
    n = length(chars)
    gaps = n - 1

    initial = Tuple.duplicate(0, gaps)

    priorities =
      Enum.reduce(0..(n - 1), initial, fn start, acc ->
        Enum.reduce(1..(n - start), acc, fn len, acc2 ->
          substring =
            chars
            |> Enum.slice(start, len)
            |> List.to_string()

          pattern_priorities = Cache.get(table, :patterns, substring, nil)

          if is_nil(pattern_priorities) do
            acc2
          else
            apply_priorities(acc2, pattern_priorities, start - 1, gaps)
          end
        end)
      end)

    word_len = n - 2

    priorities
    |> Tuple.to_list()
    |> Enum.with_index()
    |> Enum.flat_map(fn {priority, gap_index} ->
      word_position = gap_index

      cond do
        word_position <= 0 -> []
        word_position >= word_len -> []
        rem(priority, 2) == 1 -> [word_position]
        true -> []
      end
    end)
  end

  defp apply_priorities(acc, pattern_priorities, base_offset, gaps) do
    pattern_priorities
    |> Enum.with_index()
    |> Enum.reduce(acc, fn {priority, i}, acc ->
      gap = base_offset + i

      if gap >= 0 and gap < gaps do
        current = elem(acc, gap)

        if priority > current do
          put_elem(acc, gap, priority)
        else
          acc
        end
      else
        acc
      end
    end)
  end

  defp insert_hyphens(word, [], _hyphen) do
    word
  end

  defp insert_hyphens(word, points, hyphen) do
    graphemes = Parser.graphemes(word)
    do_insert(graphemes, 0, points, hyphen, [])
  end

  defp do_insert([], _idx, _points, _hyphen, acc) do
    acc
    |> Enum.reverse()
    |> Enum.join()
  end

  defp do_insert([g | rest], idx, [p | points_rest], hyphen, acc) when idx == p do
    do_insert(rest, idx + 1, points_rest, hyphen, [g, hyphen | acc])
  end

  defp do_insert([g | rest], idx, points, hyphen, acc) do
    do_insert(rest, idx + 1, points, hyphen, [g | acc])
  end
end
