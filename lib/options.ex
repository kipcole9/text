defmodule Text.Options do
  @moduledoc false

  # Option and input helpers shared by the public functions of `Text`,
  # so that no argument can make them raise. An options argument that
  # is not a keyword list is treated as no options; an option whose
  # value is invalid takes its default.

  @doc false
  @spec keyword(term()) :: keyword()
  def keyword(options) when is_list(options) do
    keep_pairs(options, [])
  end

  def keyword(options) when is_map(options) do
    options
    |> Map.to_list()
    |> keep_pairs([])
  end

  def keyword(_other) do
    []
  end

  @doc false
  @spec pairs(term()) :: [{term(), term()}]
  def pairs(entries) when is_map(entries) do
    Map.to_list(entries)
  end

  def pairs(entries) when is_list(entries) do
    keep_tuples(entries, [])
  end

  def pairs(_other) do
    []
  end

  @doc false
  @spec get(keyword(), atom(), term(), [term()] | (term() -> boolean())) :: term()
  def get(options, key, default, valid) do
    value = Keyword.get(options, key, default)

    if valid?(value, valid) do
      value
    else
      default
    end
  end

  @doc false
  @spec boolean(keyword(), atom(), boolean()) :: boolean()
  def boolean(options, key, default) do
    get(options, key, default, &is_boolean/1)
  end

  # The `:language` option: an atom, a valid string or a struct (a
  # `Localize.LanguageTag`); anything else is not a language at all and
  # takes `default`. A well-formed but unknown language is returned as
  # given, for the caller to treat as having no data.
  @doc false
  @spec language(keyword(), term()) :: term()
  def language(options, default \\ :en) do
    get(options, :language, default, &language?/1)
  end

  defp language?(language) do
    (is_atom(language) and not is_nil(language) and not is_boolean(language)) or
      string?(language) or is_struct(language)
  end

  @doc false
  @spec name(term()) :: String.t() | nil
  def name(nil) do
    nil
  end

  def name(atom) when is_atom(atom) do
    Atom.to_string(atom)
  end

  def name(term) do
    if string?(term) do
      term
    else
      nil
    end
  end

  # The valid UTF-8 strings in a list, in order; `[]` for anything
  # that is not a list. An improper list ends the walk.
  @doc false
  @spec strings(term()) :: [String.t()]
  def strings(list) when is_list(list) do
    keep_strings(list, [])
  end

  def strings(_other) do
    []
  end

  @doc false
  @spec string?(term()) :: boolean()
  def string?(text) when is_binary(text) do
    String.valid?(text)
  end

  def string?(_other) do
    false
  end

  defp valid?(value, valid) when is_list(valid) do
    value in valid
  end

  defp valid?(value, valid) when is_function(valid, 1) do
    valid.(value)
  end

  # Walks the list by hand rather than with `Enum`, so an improper
  # list ends the walk instead of raising.
  defp keep_pairs([{key, _value} = option | rest], acc) when is_atom(key) do
    keep_pairs(rest, [option | acc])
  end

  defp keep_pairs([_other | rest], acc) do
    keep_pairs(rest, acc)
  end

  defp keep_pairs(_end_of_list, acc) do
    Enum.reverse(acc)
  end

  defp keep_strings([string | rest], acc) do
    if string?(string) do
      keep_strings(rest, [string | acc])
    else
      keep_strings(rest, acc)
    end
  end

  defp keep_strings(_end_of_list, acc) do
    Enum.reverse(acc)
  end

  defp keep_tuples([{_key, _value} = pair | rest], acc) do
    keep_tuples(rest, [pair | acc])
  end

  defp keep_tuples([_other | rest], acc) do
    keep_tuples(rest, acc)
  end

  defp keep_tuples(_end_of_list, acc) do
    Enum.reverse(acc)
  end
end
