defmodule Text.Extract.Email do
  @moduledoc """
  Phase 2 validator for email-address candidates.

  Takes a scanner candidate span and validates it as an email address
  per RFC 5322 §3.4.1 (dot-atom local part) and RFC 6531 (SMTPUTF8 /
  EAI — internationalised local parts) when the `:eai` option is on.

  The host part is validated identically to URL hosts: per-label IDNA
  via `Unicode.IDNA.to_ascii/2`, then TLD lookup against the bundled
  IANA list.

  Returns a structured `%{}` record on success or `{:error, reason}` on
  rejection.

  """

  alias Text.Extract.{Link, Options, Script, Tld}

  @typedoc "Parsed email record."
  @type email_record :: %{
          email: String.t(),
          ascii: String.t(),
          span: {non_neg_integer(), non_neg_integer()},
          local: String.t(),
          host: String.t(),
          ascii_host: String.t(),
          scheme: String.t()
        }

  @typedoc "Reasons for rejecting an email candidate."
  @type reason ::
          :empty
          | :invalid_input
          | :no_local
          | :no_host
          | :invalid_local
          | :invalid_host
          | :idna_failed
          | :invalid_tld
          | :mixed_script

  # RFC 5322 atext (excluding `@` and `.` which are structural). EAI
  # mode (RFC 6531) additionally accepts any non-ASCII codepoint.
  @atext_ascii ~c"!#$%&'*+-/=?^_`{|}~" ++
                 Enum.to_list(?A..?Z) ++
                 Enum.to_list(?a..?z) ++
                 Enum.to_list(?0..?9)

  @doc """
  Validates an email candidate span.

  ### Arguments

  * `candidate` is the candidate substring as emitted by
    `Text.Extract.Scanner.scan/1`.

  * `span` is the `{start_byte, length_bytes}` tuple positioning
    `candidate` within the original source text — preserved through
    to the returned record's `:span` field.

  ### Options

  * `:eai` — when `true`, allow non-ASCII codepoints in the local part
    per RFC 6531 SMTPUTF8. Default `true`.

  * `:tld_mode` — `:iana` (default) or `:any`.

  * `:strict_idn` — `true`, `false` or a keyword list of UTS #39
    options. When it is `true` or a list, IDNA uses STD3 ASCII rules
    (rejects `_` in labels), and the host is kept only when every label
    passes the UTS #39 checks of `Text.Extract.Script.safe_host?/2`:
    that rejects hosts like `аpple.com`, where the `а` is Cyrillic, and
    `xn--80ak6aa92e.com`, Cyrillic letters that look like `apple`. The
    list may hold the `:restriction_level` and
    `:allowed_confusable_scripts` options of `safe_host?/2`:
    `[allowed_confusable_scripts: [:cyrillic]]` keeps `рус.рф`, and
    with it Cyrillic hosts that look like Latin ones. `true` is the same
    as `[]`. Default `false`.

  Unknown options, and options with an invalid value, are ignored
  and the default applies. Options may also be given as a map.

  ### Returns

  * `{:ok, record}` on success.

  * `{:error, reason}` on rejection. The reason is `:invalid_input`
    when `candidate` is not a valid UTF-8 string or `span` is not a
    pair of non-negative integers.

  ### Examples

      iex> {:ok, r} = Text.Extract.Email.validate("alice@example.com", {0, 17})
      iex> {r.local, r.host, r.span}
      {"alice", "example.com", {0, 17}}

      iex> Text.Extract.Email.validate("alice@example.fake", {0, 18})
      {:error, :invalid_tld}

  """
  @spec validate(String.t(), {non_neg_integer(), non_neg_integer()}, keyword()) ::
          {:ok, email_record()} | {:error, reason()}
  def validate(candidate, span, options \\ [])

  def validate(candidate, {start, length} = _span, options)
      when is_binary(candidate) and is_integer(start) and start >= 0 and
             is_integer(length) and length >= 0 do
    if String.valid?(candidate) do
      validate_shrunk(Link.shrink(candidate), start, options)
    else
      {:error, :invalid_input}
    end
  end

  def validate(_candidate, _span, _options) do
    {:error, :invalid_input}
  end

  defp validate_shrunk("", _start, _options) do
    {:error, :empty}
  end

  defp validate_shrunk(raw, start, options) do
    do_validate(raw, {start, byte_size(raw)}, Options.normalize(options))
  end

  defp do_validate(raw, span, options) do
    eai? = Keyword.get(options, :eai, true)
    tld_mode = Keyword.get(options, :tld_mode, :iana)
    strict = Keyword.get(options, :strict_idn, false)

    {scheme, address} = split_scheme(raw)

    with {:ok, local, host} <- split_at_at(address),
         :ok <- check_local(local, eai?),
         :ok <- check_host(host),
         {:ok, ascii_host} <- idna_host(host, strict),
         :ok <- check_tld(ascii_host, tld_mode),
         :ok <- check_script(host, strict) do
      {:ok,
       %{
         email: raw,
         ascii: scheme <> local <> "@" <> ascii_host,
         span: span,
         local: local,
         host: host,
         ascii_host: ascii_host,
         scheme: scheme
       }}
    end
  end

  # `mailto:` is kept in the reported text but is not part of the address, so it is split off before
  # the local part and host are validated and put back when the ASCII form is assembled.
  defp split_scheme(raw) do
    case Regex.run(~r/^(mailto:)(.*)$/is, raw, capture: :all_but_first) do
      [scheme, address] -> {scheme, address}
      nil -> {"", raw}
    end
  end

  # RFC 5322 / 6531: an email address is `local-part "@" domain`. We
  # split on the *last* `@` to allow `@` in the local part (quoted-
  # string form, which we do not otherwise validate but should not
  # mis-split).
  defp split_at_at(raw) do
    case String.split(raw, "@") do
      [_no_at] ->
        {:error, :no_local}

      parts ->
        {host, local_parts} = List.pop_at(parts, -1)
        {:ok, Enum.join(local_parts, "@"), host}
    end
  end

  # RFC 5322 dot-atom: 1*atext *("." 1*atext) — at least one atext
  # char, optionally followed by `.`-separated runs of atext. RFC 6531
  # extends `atext` to include any non-ASCII codepoint.
  defp check_local("", _eai) do
    {:error, :no_local}
  end

  defp check_local(local, eai?) do
    parts = String.split(local, ".")

    cond do
      Enum.any?(parts, &(&1 == "")) -> {:error, :invalid_local}
      Enum.all?(parts, &valid_atext?(&1, eai?)) -> :ok
      true -> {:error, :invalid_local}
    end
  end

  defp valid_atext?(<<>>, _eai) do
    false
  end

  defp valid_atext?(part, eai?) do
    part
    |> String.to_charlist()
    |> Enum.all?(fn c ->
      cond do
        c in @atext_ascii -> true
        eai? and c >= 0x80 -> true
        true -> false
      end
    end)
  end

  defp check_host("") do
    {:error, :no_host}
  end

  defp check_host(host) do
    labels = String.split(host, ".")

    cond do
      length(labels) < 2 ->
        {:error, :no_host}

      Enum.any?(labels, &(&1 == "")) ->
        {:error, :invalid_host}

      Enum.any?(labels, &(String.starts_with?(&1, "-") or String.ends_with?(&1, "-"))) ->
        {:error, :invalid_host}

      true ->
        :ok
    end
  end

  defp idna_host(host, strict) do
    options = [
      transitional: false,
      check_hyphens: true,
      check_bidi: true,
      check_joiners: true,
      use_std3_ascii_rules: is_list(strict)
    ]

    case Unicode.IDNA.to_ascii(host, options) do
      {:ok, ascii} -> {:ok, String.downcase(ascii)}
      {:error, _} -> {:error, :idna_failed}
    end
  end

  # `strict` is `false` or the UTS #39 options `Options` kept.
  defp check_script(_host, false) do
    :ok
  end

  defp check_script(host, checks) do
    if Script.safe_host?(host, checks) do
      :ok
    else
      {:error, :mixed_script}
    end
  end

  defp check_tld(ascii_host, mode) do
    tld =
      ascii_host
      |> String.split(".")
      |> List.last()

    if Tld.tld?(tld, mode) do
      :ok
    else
      {:error, :invalid_tld}
    end
  end
end
