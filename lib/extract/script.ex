defmodule Text.Extract.Script do
  @moduledoc """
  Homograph checks for the hosts `Text.Extract` finds, built on the
  [UTS #39](https://www.unicode.org/reports/tr39/) checks of
  `Unicode.IDNA.Security`.

  `safe_host?/2` is the check `:strict_idn` applies: it accepts a host
  only when every label would be shown in Unicode by
  `Unicode.IDNA.to_display/2`, the same per-label policy browsers use.
  A label that mixes scripts (`аpple.com`, with a Cyrillic `а`), is
  written wholly in letters that look like ASCII (`аррӏе.com`), mixes
  numbering systems or uses characters outside the UTS #39 identifier
  profile is refused, whether the host is written in Unicode or in
  `xn--` form. Each label is judged on its own, so `ελλάδα.gr` and
  `東京tokyo.jp` are accepted.

  `single_script?/1` answers the narrower question of whether one
  string is written in a single script.

  """

  alias Unicode.IDNA.Security

  @doc """
  Returns whether every label of a host is safe to show in Unicode.

  ### Arguments

  * `host` is a host name in Unicode or ASCII (`xn--`) form, without
    a port.

  * `options` is a keyword list of options.

  ### Options

  * The options of `Unicode.IDNA.to_display/2`, notably
    `:restriction_level` (default `:moderately_restrictive`) and
    `:allowed_confusable_scripts` (default `[]`).

  ### Returns

  * `true` if every label passes the UTS #39 checks, or

  * `false` if any label fails them, or if `host` or `options` is
    invalid.

  ### Examples

      iex> Text.Extract.Script.safe_host?("müller.de")
      true

      iex> Text.Extract.Script.safe_host?("ελλάδα.gr")
      true

      # Cyrillic "а" among Latin letters
      iex> Text.Extract.Script.safe_host?(<<"а"::utf8>> <> "pple.com")
      false

      # Cyrillic letters that all look like "apple", written as Punycode
      iex> Text.Extract.Script.safe_host?("xn--80ak6aa92e.com")
      false

      iex> Text.Extract.Script.safe_host?("рус.рф", allowed_confusable_scripts: [:cyrillic])
      true

  """
  @spec safe_host?(String.t(), Keyword.t()) :: boolean()
  def safe_host?(host, options \\ []) do
    case Unicode.IDNA.to_unicode(host, options) do
      {:ok, unicode} -> Unicode.IDNA.to_display(host, options) == {:ok, unicode}
      {:error, _reason} -> false
    end
  end

  @doc """
  Returns whether a string is written in a single script.

  Uses the UTS #39 §5.2 restriction level of `Unicode.IDNA.Security`:
  characters common to many scripts count for any script, and Han with
  Hiragana and Katakana, Han with Hangul, and Han with Bopomofo each
  count as one script. Every character must be in the UTS #39
  identifier profile.

  To check a host, use `safe_host?/2`, which judges each label on its
  own as browsers do.

  ### Arguments

  * `text` is a UTF-8 string.

  ### Returns

  * `true` if `text` is ASCII or written in a single script, or

  * `false` otherwise, or if `text` is not a valid UTF-8 string.

  ### Examples

      iex> Text.Extract.Script.single_script?("paypal.com")
      true

      iex> Text.Extract.Script.single_script?("müller.de")
      true

      # Cyrillic "а"
      iex> Text.Extract.Script.single_script?(<<"а"::utf8>> <> "pple.com")
      false

      iex> Text.Extract.Script.single_script?("漢字ひらがな")
      true

      iex> Text.Extract.Script.single_script?("123")
      true

      iex> Text.Extract.Script.single_script?("")
      true

  """
  @spec single_script?(String.t()) :: boolean()
  def single_script?(text) do
    Security.restriction_level(text) in [:ascii_only, :single_script]
  end
end
