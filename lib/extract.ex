defmodule Text.Extract do
  @moduledoc """
  Extract URLs and email addresses from arbitrary text at
  social-media quality.

  The extractor follows the rules that twitter-text uses (and which
  Slack, Mastodon, and most "auto-link" implementations imitate),
  layered with full UTS #46 IDNA processing for internationalised
  domain names via the `:unicode_idna` package.

  ## Pipeline

  1. **Scan** — `Text.Extract.Scanner` performs one linear pass over
     the text and emits candidate spans. Boundary rules (twitter-text
     §3) reject candidates immediately preceded by `$`, `_`, `@`, `#`,
     `-`, `.`, or alphanumerics.

  2. **Validate** — each candidate goes through `Text.Extract.Url` (or
     `Text.Extract.Email` once that ships) for:

     * RFC 3986 / RFC 5322 structural parsing.

     * UTS #46 ToASCII for every host label (rejects DISALLOWED
       codepoints, invalid hyphen positions, oversized labels, …).

     * Twitter-style host-label rules — no leading/trailing
       `-`/`_`, underscores forbidden in the registrable domain and
       TLD labels.

     * TLD lookup against `Text.Extract.Tld`'s bundled IANA list.

  3. **Termination** — `Text.Extract.Link` decides where the span ends,
     per UTS #58 §3.5.1. Trailing punctuation and unbalanced brackets
     are dropped without losing legitimate inner punctuation
     (Wikipedia-style URLs with parentheses are preserved).

  Each result is a map with the original Unicode form, the all-ASCII
  Punycode form, byte offsets into the source, and the parsed RFC 3986
  components.

  ## Phoenix integration

  `Text.Extract.autolink/2` returns `Phoenix.HTML.safe()` (a
  `{:safe, iodata}` tuple), so it drops directly into a Phoenix
  template:

  ```eex
  <%= Text.Extract.autolink(@user_post) %>
  ```

  No `raw/1` needed — Phoenix knows the iodata is already escaped
  appropriately. For non-Phoenix callers, convert with
  `Phoenix.HTML.safe_to_string/1`.

  ## Examples

      iex> Text.Extract.urls("see http://example.com today")
      ...> |> Enum.map(& &1.url)
      ["http://example.com"]

      iex> Text.Extract.urls("foo.com bar.net baz.org")
      ...> |> Enum.map(& &1.url)
      ["foo.com", "bar.net", "baz.org"]

      iex> Text.Extract.urls("see http://en.wikipedia.org/wiki/URI_(disambiguation).")
      ...> |> Enum.map(& &1.url)
      ["http://en.wikipedia.org/wiki/URI_(disambiguation)"]

  """

  alias Text.Extract.{Email, Options, Scanner, Url}

  # Characters an HTML attribute name may not contain, besides controls
  # and noncharacters (WHATWG HTML, "Attributes").
  @invalid_attribute_name_characters ~c"\"'>/= "

  @doc """
  Extracts URLs from `text`.

  ### Arguments

  * `text` is a UTF-8 string. Text that is not valid UTF-8, or is
    not a string, has no URLs.

  ### Options

  * `:require_scheme` — when `true`, only `scheme://…` URLs validate;
    schemeless candidates like `example.com` are rejected. Default
    `false` (matches Twitter / auto-linking behaviour).

  * `:schemes` — allowlist of accepted schemes. Default
    `["http", "https", "ftp", "ftps"]`.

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
    as `[]`. Default `false`.

  Unknown options, and options with an invalid value, are ignored
  and the default applies. Options may also be given as a map.

  ### Returns

  * A list of URL records in document order. Each record has
    `:url`, `:ascii`, `:span`, `:scheme`, `:userinfo`, `:host`,
    `:ascii_host`, `:port`, `:path`, `:query`, `:fragment`.

  ### Examples

      iex> [r] = Text.Extract.urls("see http://example.com today")
      iex> {r.url, r.host, r.span}
      {"http://example.com", "example.com", {4, 18}}

      iex> Text.Extract.urls("nothing here")
      ...> |> length()
      0

  """
  @spec urls(String.t(), keyword()) :: [Url.url_record()]
  def urls(text, options \\ [])

  def urls(text, options) when is_binary(text) do
    options = Options.normalize(options)

    text
    |> Scanner.scan(options)
    |> Enum.flat_map(fn
      {:url, candidate, span} ->
        case Url.validate(candidate, span, options) do
          {:ok, record} -> [record]
          {:error, _} -> []
        end

      _ ->
        []
    end)
  end

  def urls(_text, _options) do
    []
  end

  @doc """
  Extracts email addresses from `text`.

  ### Arguments

  * `text` is a UTF-8 string. Text that is not valid UTF-8, or is
    not a string, has no email addresses.

  ### Options

  * `:eai` — when `true`, allow non-ASCII codepoints in the local part
    per RFC 6531 SMTPUTF8 (e.g. `用户@example.com`). Default `true`.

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

  * A list of email records in document order. Each record has
    `:email`, `:ascii`, `:span`, `:local`, `:host`, `:ascii_host`.

  ### Examples

      iex> [r] = Text.Extract.emails("Contact alice@example.com today.")
      iex> {r.email, r.local, r.host}
      {"alice@example.com", "alice", "example.com"}

      iex> Text.Extract.emails("no email here")
      ...> |> length()
      0

  """
  @spec emails(String.t(), keyword()) :: [Email.email_record()]
  def emails(text, options \\ [])

  def emails(text, options) when is_binary(text) do
    options = Options.normalize(options)

    text
    |> Scanner.scan(options)
    |> Enum.flat_map(fn
      {:email, candidate, span} ->
        case Email.validate(candidate, span, options) do
          {:ok, record} -> [record]
          {:error, _} -> []
        end

      _ ->
        []
    end)
  end

  def emails(_text, _options) do
    []
  end

  @doc """
  Extracts both URLs and email addresses from `text`, interleaved in
  document order.

  Where a candidate matches both — e.g. `mailto:alice@example.com` —
  the email wins (it's the canonical interpretation).

  ### Arguments

  * `text` is a UTF-8 string. Text that is not valid UTF-8, or is
    not a string, has no URLs or email addresses.

  ### Options

  * Same options as `urls/2` and `emails/2` — `:require_scheme`,
    `:schemes`, `:tld_mode`, `:eai`, `:strict_idn`, `:twitter_quirks`.

  Unknown options, and options with an invalid value, are ignored
  and the default applies. Options may also be given as a map.

  ### Returns

  * A list of records each with a `:kind` field (`:url` or `:email`)
    plus the kind-specific fields. Sorted by `:span` start position.

  ### Examples

      iex> [url, email] = Text.Extract.all("Visit https://example.com or email alice@example.com.")
      iex> {url.kind, url.url, email.kind, email.email}
      {:url, "https://example.com", :email, "alice@example.com"}

      iex> Text.Extract.all("no links or emails here")
      []

  """
  @spec all(String.t(), keyword()) :: [map()]
  def all(text, options \\ [])

  def all(text, options) when is_binary(text) do
    options = Options.normalize(options)

    text
    |> Scanner.scan(options)
    |> Enum.flat_map(fn
      {:url, candidate, span} ->
        case Url.validate(candidate, span, options) do
          {:ok, r} -> [Map.put(r, :kind, :url)]
          _ -> []
        end

      {:email, candidate, span} ->
        case Email.validate(candidate, span, options) do
          {:ok, r} -> [Map.put(r, :kind, :email)]
          _ -> []
        end

      _ ->
        []
    end)
  end

  def all(_text, _options) do
    []
  end

  @doc """
  Splits `text` into a list of plain-string fragments and entity maps,
  preserving document order.

  This is the primitive `Text.Extract.autolink/2` is built on, and the
  building block users typically want when rendering extracted text:
  walk the list, leave strings alone, render entity maps however you
  like (anchors, mentions, badges, link previews, …).

  Adjacent fragments and entities concatenate to the original `text`
  byte-for-byte, so round-tripping `Enum.map_join(split, &render/1)`
  with the identity renderer reproduces the input exactly.

  ### Arguments

  * `text` is a UTF-8 string. Text that is not valid UTF-8 is
    returned as a single fragment, and anything that is not a string
    gives `[]`.

  ### Options

  * Same options as `all/2` — `:require_scheme`, `:schemes`,
    `:tld_mode`, `:eai`, `:strict_idn`, `:twitter_quirks`.

  Unknown options, and options with an invalid value, are ignored
  and the default applies. Options may also be given as a map.

  ### Returns

  * A list whose elements are either `String.t()` (plain text segments)
    or entity maps (`%{kind: :url, …}` / `%{kind: :email, …}`). Empty
    string segments are omitted, so two adjacent entities appear with
    no separator between them.

  ### Examples

      iex> Text.Extract.split("Visit https://example.com today.")
      ...> |> Enum.map(fn
      ...>   text when is_binary(text) -> {:text, text}
      ...>   entity -> {entity.kind, entity.url || entity.email}
      ...> end)
      [{:text, "Visit "}, {:url, "https://example.com"}, {:text, " today."}]

      iex> Text.Extract.split("plain text only")
      ["plain text only"]

      iex> Text.Extract.split("")
      []

  """
  @spec split(String.t(), keyword()) :: [String.t() | map()]
  def split(text, options \\ [])

  def split(text, options) when is_binary(text) do
    options = Options.normalize(options)

    text
    |> Scanner.scan(options)
    |> Enum.map(fn
      {:text, fragment} ->
        fragment

      {:url, candidate, span} ->
        case Url.validate(candidate, span, options) do
          {:ok, r} -> Map.put(r, :kind, :url)
          {:error, _} -> candidate
        end

      {:email, candidate, span} ->
        case Email.validate(candidate, span, options) do
          {:ok, r} -> Map.put(r, :kind, :email)
          {:error, _} -> candidate
        end
    end)
    |> coalesce_strings()
  end

  def split(_text, _options) do
    []
  end

  # Adjacent strings appear when a candidate fails to validate and is
  # promoted back to plain text. Coalesce them into a single fragment
  # so downstream consumers see a clean alternation.
  defp coalesce_strings(elements) do
    elements
    |> Enum.reduce([], fn
      str, [prev | rest] when is_binary(str) and is_binary(prev) ->
        [prev <> str | rest]

      el, acc ->
        [el | acc]
    end)
    |> Enum.reverse()
  end

  @doc """
  Wraps URLs and email addresses in `text` with HTML `<a>` anchors.

  Plain-text segments are HTML-escaped. Anchor display text is the
  *original* matched form (so `bücher.de` displays as `bücher.de`,
  not its Punycode); the `href` uses the ASCII Punycode form for
  URLs and `mailto:` plus the ASCII form for emails. This matches
  what every modern browser does when a user clicks an IDN link.

  For schemeless URLs (`example.com`) the `href` adds an explicit
  scheme — defaults to `https` for safety; flip via `:href_scheme`.

  ### Arguments

  * `text` is a UTF-8 string. Text that is not valid UTF-8 is
    escaped without linking anything, and anything that is not a
    string gives `{:safe, []}`.

  ### Options

  All `all/2` options pass through, plus:

  * `:href_scheme` — `:https` (default) or `:http`. Used to construct
    the `href` for schemeless URL matches like `example.com`. Any
    other value is treated as `:https`.

  * `:url_attrs` — extra HTML attributes added to every URL anchor,
    as a keyword list, a list of `{name, value}` tuples or a map.
    Defaults to `[]`. Common choices:
    `[target: "_blank", rel: "noopener noreferrer nofollow"]`. A name
    is an atom or a string, and is written only if it is a valid HTML
    attribute name: not empty, and free of spaces, controls,
    noncharacters and the characters `"`, `'`, `>`, `/` and `=`. A
    value is a string, atom or number, and is HTML-escaped; `nil` is
    written as an empty value. Any other entry is dropped.

  * `:email_attrs` — extra HTML attributes added to every email
    anchor, under the same rules as `:url_attrs`.

  * `:url_renderer` — `(entity -> iodata)` callback that fully overrides
    URL rendering. When supplied, `:url_attrs` and `:href_scheme` are
    ignored for URL output. A string result is HTML-escaped; iodata or
    `{:safe, iodata}` is written as it is. Any other result renders the
    entity's original text, escaped and without an anchor. A value
    that is not a one-argument function is ignored.

  * `:email_renderer` — `(entity -> iodata)` callback that fully
    overrides email rendering, under the same rules as `:url_renderer`.

  Unknown options, and options with an invalid value, are ignored
  and the default applies. Options may also be given as a map.

  ### Returns

  * `Phoenix.HTML.safe()` — i.e. `{:safe, iodata}`. Drop the result
    straight into a Phoenix template (`<%= autolink(text) %>`) and
    Phoenix renders it without re-escaping. For non-Phoenix callers,
    convert with `Phoenix.HTML.safe_to_string/1`. Invalid options,
    attributes and renderer results never raise; they are handled as
    described under Options. A renderer that raises is not rescued.

  ### Examples

      iex> "Visit https://example.com today."
      ...> |> Text.Extract.autolink()
      ...> |> Phoenix.HTML.safe_to_string()
      ~s|Visit <a href="https://example.com">https://example.com</a> today.|

      iex> "Email alice@example.com please."
      ...> |> Text.Extract.autolink()
      ...> |> Phoenix.HTML.safe_to_string()
      ~s|Email <a href="mailto:alice@example.com">alice@example.com</a> please.|

      iex> "foo.com is a site."
      ...> |> Text.Extract.autolink()
      ...> |> Phoenix.HTML.safe_to_string()
      ...> |> String.contains?(~s|href="https://foo.com"|)
      true

      iex> "plain text & symbols < >"
      ...> |> Text.Extract.autolink()
      ...> |> Phoenix.HTML.safe_to_string()
      "plain text &amp; symbols &lt; &gt;"

  """
  @spec autolink(String.t(), keyword()) :: Phoenix.HTML.safe()
  def autolink(text, options \\ [])

  def autolink(text, options) when is_binary(text) do
    options = Options.normalize(options)
    href_scheme = href_scheme(Keyword.get(options, :href_scheme))
    url_attrs = Keyword.get(options, :url_attrs, [])
    email_attrs = Keyword.get(options, :email_attrs, [])
    url_renderer = Keyword.get(options, :url_renderer)
    email_renderer = Keyword.get(options, :email_renderer)

    iodata =
      text
      |> split(options)
      |> Enum.map(fn
        str when is_binary(str) ->
          {:safe, escaped} = Phoenix.HTML.html_escape(str)
          escaped

        %{kind: :url} = entity ->
          if url_renderer do
            ensure_safe(url_renderer.(entity), entity.url)
          else
            render_url(entity, href_scheme, url_attrs)
          end

        %{kind: :email} = entity ->
          if email_renderer do
            ensure_safe(email_renderer.(entity), entity.email)
          else
            render_email(entity, email_attrs)
          end
      end)

    {:safe, iodata}
  end

  def autolink(_text, _options) do
    {:safe, []}
  end

  # Hand-builds an `<a>` tag as iodata. URL hosts and paths are
  # already URL-shaped (no raw markup) but we still escape via
  # `Phoenix.HTML.html_escape/1` so any oddly-shaped query strings,
  # IRI characters, or attribute values stay safe.
  defp render_url(entity, href_scheme, attrs) do
    href =
      if entity.scheme do
        entity.ascii
      else
        href_scheme <> "://" <> entity.ascii
      end

    {:safe, href_safe} = Phoenix.HTML.html_escape(href)
    {:safe, display_safe} = Phoenix.HTML.html_escape(entity.url)

    [
      ~s|<a href="|,
      href_safe,
      ~s|"|,
      render_attrs(attrs),
      ~s|>|,
      display_safe,
      ~s|</a>|
    ]
  end

  defp render_email(entity, attrs) do
    {:safe, href_safe} = Phoenix.HTML.html_escape(entity.ascii)
    {:safe, display_safe} = Phoenix.HTML.html_escape(entity.email)

    [
      ~s|<a href="mailto:|,
      href_safe,
      ~s|"|,
      render_attrs(attrs),
      ~s|>|,
      display_safe,
      ~s|</a>|
    ]
  end

  defp href_scheme(:http) do
    "http"
  end

  defp href_scheme(_other) do
    "https"
  end

  # Attribute values are escaped. Attribute names cannot be escaped, so
  # an attribute whose name is not a valid HTML attribute name, or whose
  # value is not a string, atom or number, is dropped rather than written.
  defp render_attrs(attrs) when is_list(attrs) or is_map(attrs) do
    Enum.flat_map(attrs, &render_attr/1)
  end

  defp render_attrs(_other) do
    []
  end

  defp render_attr({name, value}) do
    attribute(attribute_name(name), attribute_value(value))
  end

  defp render_attr(_other) do
    []
  end

  defp attribute({:ok, name}, {:ok, value}) do
    {:safe, escaped} = Phoenix.HTML.html_escape(value)
    [[" ", name, ~s|="|, escaped, ~s|"|]]
  end

  defp attribute(_name, _value) do
    []
  end

  defp attribute_name(nil) do
    :error
  end

  defp attribute_name(name) when is_atom(name) do
    name
    |> Atom.to_string()
    |> attribute_name()
  end

  defp attribute_name(<<_, _::binary>> = name) do
    if valid_attribute_name?(name) do
      {:ok, name}
    else
      :error
    end
  end

  defp attribute_name(_other) do
    :error
  end

  defp valid_attribute_name?(<<>>) do
    true
  end

  defp valid_attribute_name?(<<codepoint::utf8, rest::binary>>) do
    attribute_name_codepoint?(codepoint) and valid_attribute_name?(rest)
  end

  defp valid_attribute_name?(_invalid_utf8) do
    false
  end

  defp attribute_name_codepoint?(codepoint) do
    codepoint > 0x1F and codepoint not in 0x7F..0x9F and
      codepoint not in @invalid_attribute_name_characters and
      codepoint not in 0xFDD0..0xFDEF and
      rem(codepoint, 0x10000) not in [0xFFFE, 0xFFFF]
  end

  defp attribute_value(nil) do
    {:ok, ""}
  end

  defp attribute_value(value) when is_binary(value) do
    {:ok, value}
  end

  defp attribute_value(value) when is_atom(value) or is_number(value) do
    {:ok, to_string(value)}
  end

  defp attribute_value(_other) do
    :error
  end

  # Custom renderers can return either an iodata-shaped value (raw,
  # which we trust) or a `{:safe, iodata}` tuple (already-escaped).
  # Strings get HTML-escaped — same as text segments — to prevent a
  # well-intentioned `fn e -> "[#{e.url}]" end` from injecting markup.
  # Anything else, including a list or `{:safe, _}` that is not valid
  # iodata, renders the entity's original text, escaped and unlinked.
  defp ensure_safe({:safe, iodata}, original) do
    trusted_or_escaped(iodata, original)
  end

  defp ensure_safe(string, _original) when is_binary(string) do
    escape(string)
  end

  defp ensure_safe(iodata, original) when is_list(iodata) do
    trusted_or_escaped(iodata, original)
  end

  defp ensure_safe(_other, original) do
    escape(original)
  end

  defp trusted_or_escaped(iodata, original) do
    if iodata?(iodata) do
      iodata
    else
      escape(original)
    end
  end

  defp escape(string) do
    {:safe, escaped} = Phoenix.HTML.html_escape(string)
    escaped
  end

  defp iodata?(binary) when is_binary(binary) do
    true
  end

  defp iodata?(list) when is_list(list) do
    iolist?(list)
  end

  defp iodata?(_other) do
    false
  end

  defp iolist?([]) do
    true
  end

  defp iolist?([head | tail]) do
    iolist_element?(head) and iolist?(tail)
  end

  defp iolist?(tail) when is_binary(tail) do
    true
  end

  defp iolist?(_other) do
    false
  end

  defp iolist_element?(byte) when is_integer(byte) and byte in 0..255 do
    true
  end

  defp iolist_element?(binary) when is_binary(binary) do
    true
  end

  defp iolist_element?(list) when is_list(list) do
    iolist?(list)
  end

  defp iolist_element?(_other) do
    false
  end
end
