defmodule Text.Extract.Options do
  @moduledoc false

  # Normalises the options given to the public functions of
  # `Text.Extract`, `Text.Extract.Scanner`, `Text.Extract.Url` and
  # `Text.Extract.Email`, so that no option value can make them raise.
  # An option is kept only when its key is known and its value is valid;
  # anything else is dropped and the option's default applies.
  #
  # `:strict_idn` is normalised to `false` or a keyword list of the
  # UTS #39 options for `Text.Extract.Script.safe_host?/2`: `true`
  # becomes `[]`, and invalid entries of a list are dropped.

  @boolean_options [:eai, :require_scheme, :twitter_quirks]
  @restriction_levels Unicode.IDNA.Security.restriction_levels()
  @renderer_options [:url_renderer, :email_renderer]
  @attribute_options [:url_attrs, :email_attrs]
  @tld_modes [:iana, :any]
  @href_schemes [:http, :https]

  @doc false
  @spec normalize(term()) :: keyword()
  def normalize(options) when is_list(options) do
    keep_valid(options, [])
  end

  def normalize(options) when is_map(options) do
    options
    |> Map.to_list()
    |> keep_valid([])
  end

  def normalize(_other) do
    []
  end

  # Walks the list by hand rather than with `Enum`, so an improper
  # list ends the walk instead of raising.
  defp keep_valid([option | rest], acc) do
    case valid_option(option) do
      {:ok, option} -> keep_valid(rest, [option | acc])
      :error -> keep_valid(rest, acc)
    end
  end

  defp keep_valid(_end_of_list, acc) do
    Enum.reverse(acc)
  end

  defp valid_option({key, value} = option) when key in @boolean_options and is_boolean(value) do
    {:ok, option}
  end

  defp valid_option({:strict_idn, false} = option) do
    {:ok, option}
  end

  defp valid_option({:strict_idn, true}) do
    {:ok, {:strict_idn, []}}
  end

  defp valid_option({:strict_idn, checks}) when is_list(checks) do
    {:ok, {:strict_idn, idn_checks(checks, [])}}
  end

  defp valid_option({:tld_mode, mode} = option) when mode in @tld_modes do
    {:ok, option}
  end

  defp valid_option({:href_scheme, scheme} = option) when scheme in @href_schemes do
    {:ok, option}
  end

  defp valid_option({:schemes, scheme}) when is_binary(scheme) do
    {:ok, {:schemes, [scheme]}}
  end

  defp valid_option({:schemes, schemes}) when is_list(schemes) do
    {:ok, {:schemes, strings(schemes, [])}}
  end

  defp valid_option({key, renderer} = option)
       when key in @renderer_options and is_function(renderer, 1) do
    {:ok, option}
  end

  # Attribute lists are checked entry by entry when they are rendered.
  defp valid_option({key, _attributes} = option) when key in @attribute_options do
    {:ok, option}
  end

  defp valid_option(_other) do
    :error
  end

  # Keeps the string elements of a scheme list. Dropping the others
  # narrows the allowlist; it never widens it to the default.
  defp strings([element | rest], acc) when is_binary(element) do
    strings(rest, [element | acc])
  end

  defp strings([_element | rest], acc) do
    strings(rest, acc)
  end

  defp strings(_end_of_list, acc) do
    Enum.reverse(acc)
  end

  defp idn_checks([{:restriction_level, level} = check | rest], acc)
       when level in @restriction_levels do
    idn_checks(rest, [check | acc])
  end

  defp idn_checks([{:allowed_confusable_scripts, scripts} | rest], acc) when is_list(scripts) do
    idn_checks(rest, [{:allowed_confusable_scripts, atoms(scripts, [])} | acc])
  end

  defp idn_checks([_other | rest], acc) do
    idn_checks(rest, acc)
  end

  defp idn_checks(_end_of_list, acc) do
    Enum.reverse(acc)
  end

  # Keeps the atom elements of a script list. Dropping the others
  # narrows what is allowed; it never widens it.
  defp atoms([element | rest], acc) when is_atom(element) do
    atoms(rest, [element | acc])
  end

  defp atoms([_element | rest], acc) do
    atoms(rest, acc)
  end

  defp atoms(_end_of_list, acc) do
    Enum.reverse(acc)
  end
end
