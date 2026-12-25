defmodule Text.Extract.Url do
  @moduledoc """
  Phase 2 validator for URL candidates.

  Takes a scanner candidate span, applies boundary cleanup, parses the
  URL into RFC 3986 components, and validates each piece against:

  * Twitter-style host-label rules — no leading/trailing dashes,
    underscores allowed only in subdomain labels (not in the
    registrable domain or TLD).

  * UTS #46 IDNA via `Unicode.IDNA.to_ascii/2` — every non-ASCII host
    label must encode to a valid Punycode form. The original Unicode
    form is preserved in `:host`; the all-ASCII form is in
    `:ascii_host`.

  * TLD existence in the bundled IANA list (or the caller-selected
    `:tld_mode`).

  Returns a `%{}` record on success or `{:error, reason}` on rejection.

  """

  alias Text.Extract.{Link, Options, Script, Tld, Twitter}

  @typedoc "Parsed URL record."
  @type url_record :: %{
          url: String.t(),
          ascii: String.t(),
          span: {non_neg_integer(), non_neg_integer()},
          scheme: String.t() | nil,
          userinfo: String.t() | nil,
          host: String.t(),
          ascii_host: String.t(),
          port: non_neg_integer() | nil,
          path: String.t() | nil,
          query: String.t() | nil,
          fragment: String.t() | nil
        }

  @typedoc "Reasons for rejecting a URL candidate."
  @type reason ::
          :empty
          | :invalid_input
          | :no_host
          | :invalid_label
          | :invalid_tld
          | :idna_failed
          | :unsupported_scheme
          | :mixed_script
          | :twitter_quirk_rejected

  @default_schemes ~w(http https ftp ftps)

  # The scanner regex is permissive about the host's last label — it
  # just requires *some* label-shaped token. This function does the
  # TLD validation that used to live inside the regex (as a 7.5KB
  # alternation) and additionally truncates the host when a real TLD
  # appears earlier in the label sequence.
  #
  # For `example.com[Hiragana].comtest`: the regex matches all 3 host
  # labels (and the path). We walk labels right-to-left, asking
  # `Tld.tld?` for each. `comtest` fails, `comだよね` fails, `com`
  # succeeds — host truncates to `example.com` and the trailing
  # `.comtest/path` falls outside the URL.
  # UTS #46 §4.5 recognises four label separators, not just `.`, so `普遍适用测试。我爱你` is a
  # two-label host. IDNA maps them all to `.`, but the checks below run on the original host and so
  # have to split on any of them.
  @label_separators [".", "\u3002", "\uFF0E", "\uFF61"]

  @label_separator_regex ~r/[.\x{3002}\x{FF0E}\x{FF61}]/u

  @doc """
  Validates a URL candidate span.

  ### Arguments

  * `candidate` is the candidate substring as emitted by
    `Text.Extract.Scanner.scan/1`.

  * `span` is the `{start_byte, length_bytes}` tuple positioning
    `candidate` within the original source text — preserved through
    to the returned record's `:span` field.

  ### Options

  * `:require_scheme` — when `true`, only `scheme://…` URLs validate;
    schemeless candidates are rejected. Default `false`.

  * `:schemes` — allowlist of accepted schemes. Default
    `#{inspect(@default_schemes)}`.

  * `:tld_mode` — `:iana` (default) or `:any`. See `Text.Extract.Tld`.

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
    as `[]`. Default `false` (matches Twitter behaviour).

  * `:twitter_quirks` — when `true`, applies the Twitter-text-specific
    rules in `Text.Extract.Twitter` (t.co slug max 40 chars, English
    possessive `'s` stripping). Default `false`.

  Unknown options, and options with an invalid value, are ignored
  and the default applies. Options may also be given as a map.

  ### Returns

  * `{:ok, record}` on success.

  * `{:error, reason}` if the candidate fails validation. `record`
    fields are documented in the module docs. The reason is
    `:invalid_input` when `candidate` is not a valid UTF-8 string or
    `span` is not a pair of non-negative integers.

  ### Examples

      iex> {:ok, r} = Text.Extract.Url.validate("http://example.com", {0, 18})
      iex> {r.scheme, r.host, r.span}
      {"http", "example.com", {0, 18}}

      iex> Text.Extract.Url.validate("http://no-tld", {0, 13})
      {:error, :invalid_tld}

  """
  @spec validate(String.t(), {non_neg_integer(), non_neg_integer()}, keyword()) ::
          {:ok, url_record()} | {:error, reason()}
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
    require_scheme = Keyword.get(options, :require_scheme, false)
    schemes = Keyword.get(options, :schemes, @default_schemes)
    tld_mode = Keyword.get(options, :tld_mode, :iana)
    strict = Keyword.get(options, :strict_idn, false)
    quirks? = Keyword.get(options, :twitter_quirks, false)

    with {:ok, parsed} <- parse(raw),
         :ok <- check_scheme(parsed, schemes, require_scheme),
         {:ok, parsed, raw, span} <- truncate_to_tld(parsed, raw, span, tld_mode),
         {:ok, ascii_host} <- idna_host(parsed.host, strict),
         :ok <- check_host_labels(parsed.host),
         :ok <- check_script(parsed.host, strict) do
      record = build_record(raw, span, parsed, ascii_host)
      maybe_twitter_quirks(record, raw, quirks?)
    end
  end

  # `strict` is `false` or the UTS #39 options `Options` kept.
  defp check_script(_host, false) do
    :ok
  end

  defp check_script(host, checks) do
    if Script.safe_host?(strip_root_label(host), checks) do
      :ok
    else
      {:error, :mixed_script}
    end
  end

  defp maybe_twitter_quirks(record, _raw, false) do
    {:ok, record}
  end

  defp maybe_twitter_quirks(record, raw, true) do
    Twitter.apply({:ok, record}, raw)
  end

  # ---- TLD walk and truncation ----------------------------------------

  defp split_labels(host) do
    String.split(host, @label_separators)
  end

  # A fully qualified domain name may carry an explicit root label — `foo.example.com.` names the
  # same host as `foo.example.com`. Splitting leaves a trailing empty label, which both the label
  # rules and IDNA reject as malformed, so it is dropped before either sees the host. The original
  # spelling is untouched in the reported URL, since only the parsed host is normalised.
  defp strip_root_label(host) do
    if String.length(host) > 1 and String.ends_with?(host, @label_separators) do
      String.slice(host, 0..-2//1)
    else
      host
    end
  end

  defp truncate_to_tld(parsed, raw, span, tld_mode) do
    host = strip_root_label(parsed.host)
    labels = split_labels(host)
    label_count = length(labels)
    label_pos = find_tld_position(labels, tld_mode)
    mid_pos = find_mid_label_tld(host, tld_mode)

    cond do
      label_pos == label_count and is_nil(mid_pos) ->
        # Full host already ends in a TLD; no truncation.
        {:ok, parsed, raw, span}

      is_nil(label_pos) and is_nil(mid_pos) ->
        # No TLD anywhere in the host.
        {:error, :invalid_tld}

      true ->
        # Pick the truncation that retains the most of the host. A
        # mid-label TLD always sits *inside* a label, so its byte
        # position is between two label-end positions; comparing on
        # byte offset gives the most-permissive choice.
        label_byte_pos = label_byte_offset(host, label_pos)
        truncated_host = pick_truncated_host(host, label_byte_pos, mid_pos)

        truncated_parsed = %{
          parsed
          | host: truncated_host,
            port: nil,
            path: nil,
            query: nil,
            fragment: nil
        }

        truncated_raw = rebuild_raw(truncated_parsed)
        {start, _len} = span
        {:ok, truncated_parsed, truncated_raw, {start, byte_size(truncated_raw)}}
    end
  end

  defp label_byte_offset(_host, nil) do
    -1
  end

  defp label_byte_offset(_host, 0) do
    0
  end

  # Splitting with the separators kept gives `[label, sep, label, sep, …]`, so the first
  # `2 * count - 1` elements are exactly the labels wanted plus the separators between them. Summing
  # their sizes is correct whatever the separators are; the previous `+ label_count - 1` assumed
  # every separator was one byte, which `。` is not.
  defp label_byte_offset(host, label_count) do
    @label_separator_regex
    |> Regex.split(host, include_captures: true)
    |> Enum.take(2 * label_count - 1)
    |> Enum.map(&byte_size/1)
    |> Enum.sum()
  end

  defp pick_truncated_host(host, label_pos, nil) do
    binary_part(host, 0, label_pos)
  end

  defp pick_truncated_host(host, label_pos, mid_pos) do
    pos = max(label_pos, mid_pos)
    binary_part(host, 0, pos)
  end

  # Walks labels right-to-left, returning the count of labels in the
  # longest valid prefix (i.e. the prefix whose last label is a known
  # TLD). Returns `nil` if no label is a TLD or the host has fewer
  # than 2 labels.
  defp find_tld_position(labels, _tld_mode) when length(labels) < 2 do
    nil
  end

  defp find_tld_position(labels, tld_mode) do
    count = length(labels)

    Enum.find_value(count..2//-1, fn n ->
      label = Enum.at(labels, n - 1)

      if known_tld?(label, tld_mode) do
        n
      end
    end)
  end

  # Mid-label TLD detection for mixed-script labels in scheme URLs.
  #
  # The OLD scanner regex baked in a 7.5 KB alternation of every IANA
  # TLD as the required last label. That alternation, combined with a
  # `(?![A-Za-z0-9_-])` lookahead, meant the regex engine would
  # naturally truncate `example.comだよね.comtest` to `example.com`
  # via backtracking — `comtest` and `comだよね` aren't TLDs but `com`
  # ending right before the Hiragana `だ` is.
  #
  # With the alternation moved out of the regex, full-label truncation
  # alone misses this case. This helper walks the original host
  # string looking for ASCII letter runs that end at a script-boundary
  # (right before a non-ASCII codepoint) and form a known TLD. The
  # latest such position wins.
  #
  # Cheap and safe to skip when the host has no non-ASCII characters
  # — full-label truncation handles the all-ASCII case completely.
  defp find_mid_label_tld(host, tld_mode) do
    if all_ascii?(host) do
      nil
    else
      ~r/[A-Za-z0-9_\-]+/u
      |> Regex.scan(host, return: :index)
      |> Enum.flat_map(&tld_end_position(&1, host, tld_mode))
      |> case do
        [] -> nil
        positions -> Enum.max(positions)
      end
    end
  end

  # Given one regex match `[{start, len}]` inside `host`, return `[end]`
  # if the match is an ASCII label preceded by `.` and followed by a
  # non-ASCII codepoint that resolves to a known TLD; otherwise `[]`.
  defp tld_end_position([{start, len}], host, tld_mode) do
    prev =
      if start == 0 do
        nil
      else
        :binary.at(host, start - 1)
      end

    next =
      if start + len < byte_size(host) do
        :binary.at(host, start + len)
      else
        nil
      end

    if prev == ?. and not is_nil(next) and next >= 0x80 do
      ascii_run = binary_part(host, start, len)

      if known_tld?(ascii_run, tld_mode) do
        [start + len]
      else
        []
      end
    else
      []
    end
  end

  defp all_ascii?(<<>>) do
    true
  end

  defp all_ascii?(<<byte, rest::binary>>) when byte < 0x80 do
    all_ascii?(rest)
  end

  defp all_ascii?(_) do
    false
  end

  # A label is a "known TLD" if either its raw form (case-folded) or
  # its IDNA-encoded ASCII form is in the bundled set under `mode`.
  # The IDNA conversion is best-effort — failures fall back to the raw
  # label, which is fine because the IANA list is in lowercase ASCII /
  # `xn--` Punycode and a non-IDNA-convertible label can't match it.
  defp known_tld?(label, mode) do
    if Tld.tld?(label, mode) do
      true
    else
      case Unicode.IDNA.to_ascii(label) do
        {:ok, ascii} -> Tld.tld?(ascii, mode)
        _ -> false
      end
    end
  end

  defp rebuild_raw(parsed) do
    scheme_part =
      if parsed.scheme do
        parsed.scheme <> "://"
      else
        ""
      end

    userinfo_part =
      if parsed.userinfo do
        parsed.userinfo <> "@"
      else
        ""
      end

    port_part =
      if parsed.port do
        ":" <> Integer.to_string(parsed.port)
      else
        ""
      end

    path_part = parsed.path || ""

    query_part =
      if parsed.query do
        "?" <> parsed.query
      else
        ""
      end

    fragment_part =
      if parsed.fragment do
        "#" <> parsed.fragment
      else
        ""
      end

    scheme_part <>
      userinfo_part <>
      parsed.host <>
      port_part <>
      path_part <>
      query_part <>
      fragment_part
  end

  # ---- parsing ---------------------------------------------------------

  # Split `raw` into RFC 3986 components: scheme://userinfo@host:port/path?query#fragment.
  # Schemeless inputs (where `raw` does not contain `://`) are accepted
  # — `:scheme` will be `nil` on the parsed result.
  defp parse(raw) do
    {scheme, rest} = split_scheme(raw)
    {body, fragment} = split_trailing(rest, "#")
    {body, query} = split_trailing(body, "?")
    {authority, path} = split_path(body)
    {userinfo, host_port} = split_userinfo(authority)
    {host, port} = split_port(host_port)

    if host == "" do
      {:error, :no_host}
    else
      {:ok,
       %{
         scheme: scheme,
         userinfo: userinfo,
         host: host,
         port: port,
         path: path,
         query: query,
         fragment: fragment
       }}
    end
  end

  defp split_scheme(raw) do
    case String.split(raw, "://", parts: 2) do
      [s, r] ->
        if Regex.match?(~r/\A[A-Za-z][A-Za-z0-9+.\-]*\z/, s) do
          {String.downcase(s), r}
        else
          {nil, raw}
        end

      _ ->
        {nil, raw}
    end
  end

  # Split off the tail of `body` at the first `separator`. Returns
  # `{body_without_tail, tail_or_nil}`.
  defp split_trailing(body, separator) do
    case String.split(body, separator, parts: 2) do
      [b, tail] -> {b, tail}
      [b] -> {b, nil}
    end
  end

  defp split_path(body) do
    case String.split(body, "/", parts: 2) do
      [a, p] -> {a, "/" <> p}
      [a] -> {a, nil}
    end
  end

  defp split_userinfo(authority) do
    case String.split(authority, "@", parts: 2) do
      [u, hp] -> {u, hp}
      [hp] -> {nil, hp}
    end
  end

  defp split_port(host_port) do
    case Regex.run(~r/\A(.+?):(\d+)\z/, host_port) do
      [_, h, p] -> {h, String.to_integer(p)}
      _ -> {host_port, nil}
    end
  end

  # ---- scheme check ----------------------------------------------------

  defp check_scheme(%{scheme: nil}, _schemes, true) do
    {:error, :unsupported_scheme}
  end

  defp check_scheme(%{scheme: nil}, _schemes, false) do
    :ok
  end

  defp check_scheme(%{scheme: scheme}, schemes, _require) do
    if scheme in schemes do
      :ok
    else
      {:error, :unsupported_scheme}
    end
  end

  # ---- IDNA -----------------------------------------------------------

  # Run the host through UTS #46 ToASCII. ASCII-only hosts pass through
  # unchanged; IDN hosts get Punycoded. Any IDNA failure (DISALLOWED
  # codepoint, hyphen rule violation, oversized label, …) rejects the
  # candidate entirely.
  defp idna_host(host, strict) do
    options = [
      transitional: false,
      check_hyphens: true,
      check_bidi: true,
      check_joiners: true,
      use_std3_ascii_rules: is_list(strict)
    ]

    case Unicode.IDNA.to_ascii(strip_root_label(host), options) do
      {:ok, ascii} -> {:ok, String.downcase(ascii)}
      {:error, _reason} -> {:error, :idna_failed}
    end
  end

  # ---- host label rules -----------------------------------------------

  # Twitter-text rules on the *original* (not-yet-IDNA-encoded) host
  # labels. These are stricter than IDNA in some places (no leading
  # or trailing dashes/underscores) and looser in others (allows `_`
  # in subdomain labels).
  defp check_host_labels(host) do
    labels =
      host
      |> strip_root_label()
      |> split_labels()

    label_count = length(labels)

    cond do
      label_count < 2 ->
        {:error, :no_host}

      Enum.any?(labels, &(&1 == "")) ->
        {:error, :invalid_label}

      true ->
        labels
        |> Enum.with_index()
        |> Enum.reduce_while(:ok, fn {label, index}, _acc ->
          tld? = index == label_count - 1
          registrable? = index == label_count - 2
          subdomain? = index < label_count - 2

          if valid_label?(label, tld?, registrable?, subdomain?) do
            {:cont, :ok}
          else
            {:halt, {:error, :invalid_label}}
          end
        end)
    end
  end

  defp valid_label?(label, tld?, registrable?, _subdomain?) do
    label_shape_valid?(label) and not label_forbids_underscore?(label, tld?, registrable?)
  end

  # Length / hyphen / underscore boundary rules — the DNS label rules
  # that apply regardless of position in the hostname.
  defp label_shape_valid?(label) do
    label != "" and
      String.length(label) <= 63 and
      not String.starts_with?(label, "-") and
      not String.ends_with?(label, "-") and
      not String.starts_with?(label, "_") and
      not String.ends_with?(label, "_")
  end

  # TLD and registrable labels additionally forbid underscores anywhere
  # in the label (subdomain labels may still contain them).
  defp label_forbids_underscore?(label, tld?, registrable?) do
    (tld? or registrable?) and contains_underscore?(label)
  end

  defp contains_underscore?(label) do
    String.contains?(label, "_")
  end

  # ---- record builder --------------------------------------------------

  defp build_record(raw, span, parsed, ascii_host) do
    ascii_url = build_ascii_url(parsed, ascii_host)

    %{
      url: raw,
      ascii: ascii_url,
      span: span,
      scheme: parsed.scheme,
      userinfo: parsed.userinfo,
      host: parsed.host,
      ascii_host: ascii_host,
      port: parsed.port,
      path: parsed.path,
      query: parsed.query,
      fragment: parsed.fragment
    }
  end

  defp build_ascii_url(parsed, ascii_host) do
    scheme_part =
      if parsed.scheme do
        parsed.scheme <> "://"
      else
        ""
      end

    userinfo_part =
      if parsed.userinfo do
        parsed.userinfo <> "@"
      else
        ""
      end

    port_part =
      if parsed.port do
        ":" <> Integer.to_string(parsed.port)
      else
        ""
      end

    path_part = parsed.path || ""

    query_part =
      if parsed.query do
        "?" <> parsed.query
      else
        ""
      end

    fragment_part =
      if parsed.fragment do
        "#" <> parsed.fragment
      else
        ""
      end

    scheme_part <>
      userinfo_part <>
      ascii_host <>
      port_part <>
      path_part <>
      query_part <>
      fragment_part
  end
end
