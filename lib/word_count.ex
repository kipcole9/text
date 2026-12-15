defmodule Text.Word do
  @moduledoc """
  Implements word counting for lists, streams and flows.

  ## Tokenization

  Word counting separates a text into tokens via a caller-supplied
  splitter function. The **default splitter is `String.split/1`**,
  which splits only on Unicode whitespace. This default has two
  important properties to be aware of:

  * **It does not implement Unicode word segmentation (UAX #29).**
    `String.split/1` is a fast byte-level whitespace split. It does
    not respect the boundary rules in
    [UAX #29](https://unicode.org/reports/tr29/) — for example, it
    keeps `don't`, `co-operate`, `U.S.`, and `1,200` as single
    tokens, where UAX #29 would emit several. For frequency counting
    this is usually the desired behaviour, but if you need standards-
    compliant boundaries (e.g. for cursor movement, search
    highlighting, or linguistic analysis) pass an explicit splitter
    that delegates to `Unicode.String.split/2`. See examples below.

  * **It does not work for languages that don't use whitespace
    between words.** Chinese, Japanese, Korean, Thai, Lao, Khmer, and
    Burmese (Myanmar) write running text without spaces. Calling
    `word_count/1` on text in those languages with the default
    splitter will return the entire passage (or large punctuation-
    delimited chunks of it) as a single "word". For these languages
    you must pass a splitter that uses dictionary-based segmentation,
    e.g. `&Unicode.String.split(&1, break: :word, locale: :zh,
    trim: true)`.

  ### Choosing a splitter

  | Splitter | Behaviour | When to use |
  |---|---|---|
  | `&String.split/1` (default) | Whitespace only, ~50–100× faster than UAX | English / Western prose, fast counting |
  | `&Unicode.String.split(&1, break: :word, trim: true)` | UAX #29 segmentation | Standards-compliant boundaries; required for CJK/SE-Asian text (with `:locale`) |
  | `&Regex.split(~r/\\W+/u, &1, trim: true)` | Alphabetic runs only | Strip all punctuation, ASCII-only words |

  Note that `Unicode.String.split/2` with `break: :word` produces
  punctuation tokens (`","`, `"."`, `"'"`, etc.) as their own words.
  Filter or rejoin those before frequency counting if you only want
  alphabetic tokens.
  """

  @typedoc "Enumerable types for word counting"
  @type text :: Flow.t() | File.Stream.t() | String.t() | [String.t(), ...]

  @typedoc "A list of words and their frequencies in a text"
  @type frequency_list :: [{String.t(), pos_integer}]

  @typedoc "A function to split text"
  @type splitter :: function()

  @doc """
  Counts the number of words in a string,
  `File.Stream`, or `Flow`.

  ### Arguments

  * `text` is either a `String.t`, `Flow.t`,
    `File.Stream.t` or a list of strings.

  * `splitter` is an arity-1 function that takes a string and
    returns a list of tokens. The default is `&String.split/1`,
    which splits only on Unicode whitespace.

  ### Returns

  * A list of 2-tuples of the form `{word, count}`,
    referred to as a frequency list.

  Text that is not a valid UTF-8 string, list elements that are not,
  and tokens the splitter returns that are not, are not counted. A
  `splitter` that is not an arity-1 function is replaced by the
  default.

  ### Notes on the default splitter

  The default `&String.split/1` is fast but **does not** implement
  Unicode word segmentation (UAX #29) and **does not** work for
  languages that write without spaces between words (Chinese,
  Japanese, Korean, Thai, Lao, Khmer, Burmese). On such input the
  whole passage will be returned as a single token (or as a small
  number of punctuation-delimited chunks).

  See the module documentation for a full discussion of splitter
  choices.

  ### Examples

      # English / Western prose — default splitter is fine.
      Text.Word.word_count("the quick brown fox the lazy dog")
      #=> [{"the", 2}, {"quick", 1}, {"brown", 1}, ...]

      # Chinese — must use dictionary-aware UAX segmentation.
      splitter = &Unicode.String.split(&1, break: :word, locale: :zh, trim: true)
      Text.Word.word_count("中文文本不使用空格", splitter)

      # Standards-compliant Western tokenization, with punctuation
      # tokens filtered out.
      uax_alpha = fn text ->
        text
        |> Unicode.String.split(break: :word, trim: true)
        |> Enum.reject(&Regex.match?(~r/^\\W+$/u, &1))
      end
      Text.Word.word_count("Don't stop — believe!", uax_alpha)

  """
  @spec word_count(Flow.t() | File.Stream.t() | String.t() | [String.t()], splitter) ::
          frequency_list

  def word_count(text, splitter \\ &String.split/1)

  def word_count(text, splitter) when is_binary(text) do
    word_count([text], splitter)
  end

  def word_count(list, splitter) when is_list(list) do
    list
    |> Flow.from_enumerable()
    |> word_count(splitter)
  end

  def word_count(%File.Stream{} = stream, splitter) do
    stream
    |> Flow.from_enumerable()
    |> word_count(splitter)
  end

  def word_count(%Flow{} = stream, splitter) do
    tokenize = tokenizer(splitter)
    table = :ets.new(:word_count, [{:write_concurrency, true}, :public])

    stream
    |> Flow.flat_map(tokenize)
    |> Flow.map(&:ets.update_counter(table, &1, {2, 1}, {&1, 0}))
    |> Flow.run()

    list = :ets.tab2list(table)
    :ets.delete(table)

    list
  end

  def word_count(_text, _splitter) do
    []
  end

  # Wraps the splitter so that only valid UTF-8 strings reach it and
  # only valid UTF-8 strings come out of it. A splitter that is not an
  # arity-1 function is replaced by the default.
  defp tokenizer(splitter) when is_function(splitter, 1) do
    fn element ->
      if Text.Options.string?(element) do
        element
        |> splitter.()
        |> strings()
      else
        []
      end
    end
  end

  defp tokenizer(_splitter) do
    tokenizer(&String.split/1)
  end

  defp strings(tokens) when is_list(tokens) do
    Enum.filter(tokens, &Text.Options.string?/1)
  end

  defp strings(_tokens) do
    []
  end

  @doc """
  Counts the total number of words in a frequency list.

  ### Arguments

  * `frequency_list` is a list of frequencies returned from
    `Text.Word.word_count/2`.

  ### Returns

  * An integer number of words. Entries that are not a `{word, count}`
    pair are not counted, and anything but a list counts as `0`.

  ### Notes

  The total reflects whatever tokenization was used to build
  `frequency_list`. With the default `String.split/1` splitter the
  count is the number of whitespace-separated tokens, which:

  * counts contractions (`don't`), hyphenations (`co-operate`),
    abbreviations (`U.S.`) and decimals (`1,200`) as a single word
    each — typically what a frequency-counter wants;

  * undercounts radically on Chinese / Japanese / Korean / Thai /
    Lao / Khmer / Burmese, where the entire input may collapse to a
    single token. Use a UAX/dictionary-aware splitter via
    `word_count/2` for those languages.

  ### Examples

  """
  @spec total_word_count(frequency_list) :: non_neg_integer
  def total_word_count(frequency_list) do
    frequency_list
    |> entries()
    |> Enum.reduce(0, fn {_word, count}, acc -> acc + count end)
  end

  @doc """
  Counts the average word length in a
  frequency list.

  ### Arguments

  * `frequency_list` is a list of frequencies
    returned from `Text.Word.word_count/2`.

  ### Returns

  * A float representing the average word length. Entries that are not
    a `{word, count}` pair are not counted, and `0.0` is returned when
    no word is.

  ### Examples

  """
  @spec average_word_length(frequency_list) :: float
  def average_word_length(frequency_list) do
    {all, count} =
      frequency_list
      |> entries()
      |> Enum.reduce({0, 0}, fn {word, count}, {all, total_count} ->
        all = all + String.length(word) * count
        total_count = total_count + count
        {all, total_count}
      end)

    average(all, count)
  end

  defp average(_all, 0) do
    0.0
  end

  defp average(all, count) do
    all / count
  end

  @doc """
  Sorts the words in a frequency list by frequency.

  ### Arguments

  * `frequency_list` is a list of frequencies returned from
    `Text.Word.word_count/2`.

  * `direction` is either `:asc` or `:desc`. The default is `:desc`.

  ### Returns

  * The `frequency_list` sorted in the direction specified. Entries
    that are not a `{word, count}` pair are dropped, a `direction`
    other than `:asc` sorts in descending order, and anything but a
    list sorts to `[]`.

  ### Examples

  """
  @spec sort(frequency_list, :asc | :desc) :: frequency_list
  def sort(frequency_list, direction \\ :desc)

  def sort(frequency_list, :asc) do
    frequency_list
    |> entries()
    |> Enum.sort_by(&elem(&1, 1))
  end

  def sort(frequency_list, _desc) do
    frequency_list
    |> entries()
    |> Enum.sort(&(elem(&1, 1) > elem(&2, 1)))
  end

  # The well-formed `{word, count}` entries of a frequency list.
  defp entries(frequency_list) when is_list(frequency_list) do
    keep_entries(frequency_list, [])
  end

  defp entries(_frequency_list) do
    []
  end

  defp keep_entries([{word, count} = entry | rest], acc)
       when is_binary(word) and is_integer(count) and count >= 0 do
    if String.valid?(word) do
      keep_entries(rest, [entry | acc])
    else
      keep_entries(rest, acc)
    end
  end

  defp keep_entries([_other | rest], acc) do
    keep_entries(rest, acc)
  end

  defp keep_entries(_end_of_list, acc) do
    Enum.reverse(acc)
  end
end
