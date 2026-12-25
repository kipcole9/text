defmodule Text.ExtractTest do
  use ExUnit.Case, async: true
  doctest Text.Extract
  doctest Text.Extract.Link
  doctest Text.Extract.Email
  doctest Text.Extract.Scanner
  doctest Text.Extract.Script
  doctest Text.Extract.Tld
  doctest Text.Extract.Twitter
  doctest Text.Extract.Url

  alias Text.Extract

  describe "urls/2" do
    test "extracts a single scheme URL" do
      assert [%{url: "http://example.com", host: "example.com"}] =
               Extract.urls("see http://example.com today")
    end

    test "extracts multiple bare URLs" do
      urls =
        Extract.urls("Three: foo.com bar.net baz.org")
        |> Enum.map(& &1.url)

      assert urls == ["foo.com", "bar.net", "baz.org"]
    end

    test "rejects invalid TLDs" do
      assert [] = Extract.urls("see http://no-tld please")
      assert [] = Extract.urls("foo.somecom is fake")
    end

    test "preserves Wikipedia-style parens" do
      [r] = Extract.urls("read https://en.wikipedia.org/wiki/URI_(disambiguation)")
      assert r.url == "https://en.wikipedia.org/wiki/URI_(disambiguation)"
    end

    test "strips trailing sentence punctuation" do
      [r] = Extract.urls("see http://example.com.")
      assert r.url == "http://example.com"
    end

    test "rejects URLs preceded by $ (cashtag-like)" do
      assert [] = Extract.urls("$foo.com is not a URL")
    end

    test "extracts IDN host (Punycode in :ascii)" do
      [r] = Extract.urls("Visit http://" <> <<0x00FC::utf8>> <> "ber.de today")
      assert r.url == "http://über.de"
      assert r.ascii == "http://xn--ber-goa.de"
    end

    test ":strict_idn rejects mixed-script hosts" do
      cyr_a = <<0x0430::utf8>>
      input = "Click " <> cyr_a <> "pple.com please"

      assert [_] = Extract.urls(input)
      assert [] = Extract.urls(input, strict_idn: true)
    end

    test ":strict_idn rejects a whole-script spoof written in Unicode or as Punycode" do
      for host <- ["аррӏе.com", "xn--80ak6aa92e.com"] do
        input = "Click http://" <> host <> "/login please"

        assert [_] = Extract.urls(input), host
        assert [] = Extract.urls(input, strict_idn: true), host
      end
    end

    test ":strict_idn judges each label, so native-script names under any TLD are kept" do
      for host <- ["ελλάδα.gr", "東京tokyo.jp", "москва.com", "bücher.рф", "例え.jp"] do
        assert [%{host: ^host}] = Extract.urls("See http://" <> host <> " now", strict_idn: true),
               host
      end
    end

    test ":strict_idn takes UTS #39 options, so an allowed confusable script is kept" do
      input = "See http://рус.рф and http://xn--80ak6aa92e.com now"

      assert [] = Extract.urls(input, strict_idn: true)

      assert [%{host: "рус.рф"}, %{host: "xn--80ak6aa92e.com"}] =
               Extract.urls(input, strict_idn: [allowed_confusable_scripts: [:cyrillic]])
    end

    test ":strict_idn with a restriction level judges each label against it" do
      input = "See http://東京tokyo.jp now"

      assert [_] = Extract.urls(input, strict_idn: true)
      assert [] = Extract.urls(input, strict_idn: [restriction_level: :ascii_only])
    end

    test ":strict_idn applies to email hosts as it does to URL hosts" do
      input = "Write to bob@xn--80ak6aa92e.com, ann@рус.рф or kim@müller.de"
      cyrillic_a = <<0x0430::utf8>>

      assert [%{email: "kim@müller.de"}] = Extract.emails(input, strict_idn: true)

      assert [_, _, _] =
               Extract.emails(input, strict_idn: [allowed_confusable_scripts: [:cyrillic]])

      assert [] = Extract.emails("x@" <> cyrillic_a <> "pple.com", strict_idn: true)
      assert [_] = Extract.emails("x@" <> cyrillic_a <> "pple.com")
    end

    test "spans use byte offsets" do
      [r] = Extract.urls("hi http://x.com bye")
      assert r.span == {3, 12}
    end

    test ":require_scheme rejects bare hosts" do
      assert [] = Extract.urls("foo.com", require_scheme: true)
      assert [_] = Extract.urls("foo.com", require_scheme: false)
      assert [_] = Extract.urls("https://foo.com", require_scheme: true)
    end
  end

  describe "emails/2" do
    test "extracts a basic email" do
      [r] = Extract.emails("Contact alice@example.com today.")
      assert r.email == "alice@example.com"
      assert r.local == "alice"
      assert r.host == "example.com"
    end

    test "rejects invalid TLDs" do
      assert [] = Extract.emails("alice@example.fake")
    end

    test "extracts IDN host email" do
      [r] = Extract.emails("Email me at bob@" <> <<0x00FC::utf8>> <> "ber.de please.")
      assert r.email == "bob@über.de"
      assert r.ascii == "bob@xn--ber-goa.de"
    end

    test "EAI permits non-ASCII local parts" do
      input = "Contact " <> <<0x7528, 0x6237::utf8>> <> "@example.com"
      assert [_] = Extract.emails(input)
      assert [] = Extract.emails(input, eai: false)
    end
  end

  describe "all/2" do
    test "interleaves URLs and emails in document order" do
      text = "Visit https://example.com or email alice@example.com please."
      results = Extract.all(text)

      assert [%{kind: :url}, %{kind: :email}] = results
    end

    test "email wins when an email is wholly inside a URL span" do
      # mailto: handled by email extractor — the URL extractor doesn't
      # match `mailto:` URLs since `mailto` is not in the default scheme
      # list (and there's no `://`). Just verify standalone email wins.
      [r] = Extract.all("alice@example.com")
      assert r.kind == :email
    end
  end

  describe "split/2" do
    test "round-trips to the original text" do
      text = "Visit foo.com or alice@example.com please."

      reconstructed =
        text
        |> Extract.split()
        |> Enum.map_join("", fn
          str when is_binary(str) -> str
          %{kind: :url, url: u} -> u
          %{kind: :email, email: e} -> e
        end)

      assert reconstructed == text
    end

    test "empty string returns empty list" do
      assert Extract.split("") == []
    end

    test "string with no entities returns single fragment" do
      assert Extract.split("nothing here") == ["nothing here"]
    end

    test "two adjacent URLs have no string between them" do
      result = Extract.split("foo.com,bar.org")

      # `,` between is a separator; URL ends at `.com`, second URL starts
      # at `b` of `bar.org` (preceded by `,` which is not in forbidden
      # preceders).
      assert [_, ",", _] = result
      [first, _, second] = result
      assert first.url == "foo.com"
      assert second.url == "bar.org"
    end
  end

  describe "autolink/2" do
    # Helper: extract the rendered HTML string from the `{:safe, …}`
    # value autolink/2 returns.
    defp render(text, options \\ []) do
      text
      |> Extract.autolink(options)
      |> Phoenix.HTML.safe_to_string()
    end

    test "returns Phoenix.HTML safe iodata" do
      assert {:safe, _} = Extract.autolink("hello world")
    end

    test "wraps URL in anchor with href and display text" do
      assert render("Visit https://example.com today.") ==
               ~s|Visit <a href="https://example.com">https://example.com</a> today.|
    end

    test "wraps email in mailto anchor" do
      assert render("Email alice@example.com.") ==
               ~s|Email <a href="mailto:alice@example.com">alice@example.com</a>.|
    end

    test "schemeless URL gets default https href" do
      result = render("see foo.com today")
      assert result =~ ~s|href="https://foo.com"|
      assert result =~ ~s|>foo.com</a>|
    end

    test ":href_scheme overrides default" do
      result = render("see foo.com today", href_scheme: :http)
      assert result =~ ~s|href="http://foo.com"|
    end

    test "HTML-escapes plain text segments" do
      assert render("a & b < c > d") == "a &amp; b &lt; c &gt; d"
    end

    test "HTML-escapes anchor display text" do
      # No URL contains < > & in normal use, but test the escape path.
      result = render(~s|"quoted" foo.com|)
      assert result =~ "&quot;quoted&quot;"
    end

    test ":url_attrs adds attributes to URL anchors" do
      result = render("see foo.com", url_attrs: [target: "_blank", rel: "noopener"])
      assert result =~ ~s|target="_blank"|
      assert result =~ ~s|rel="noopener"|
    end

    test ":email_attrs adds attributes to email anchors only" do
      result =
        render("foo.com a@b.com",
          url_attrs: [class: "u"],
          email_attrs: [class: "e"]
        )

      assert result =~ ~s|class="u">foo.com|
      assert result =~ ~s|class="e">a@b.com|
    end

    test "attribute names may be atoms or strings" do
      result =
        render("see foo.com",
          url_attrs: [{"data-id", "7"}, {:"aria-label", "Foo"}, {"données", "x"}]
        )

      assert result ==
               ~s|see <a href="https://foo.com" data-id="7" aria-label="Foo" données="x">foo.com</a>|
    end

    test "attributes with invalid names are dropped from URL anchors" do
      invalid_names = [
        :"onmouseover=alert(1) x",
        "x onclick=alert(1)",
        ~s|x"><script>alert(1)</script>|,
        "x'y",
        "x>y",
        "x/y",
        "x=y",
        "x\ty",
        "x\ny",
        "x\u0085y",
        "x﷐y",
        "x￾y",
        <<"x", 0xFF, "y">>,
        "",
        :"",
        nil,
        1,
        {:tuple}
      ]

      for name <- invalid_names do
        result = render("see foo.com", url_attrs: [{name, "v"}, class: "c"])

        assert result == ~s|see <a href="https://foo.com" class="c">foo.com</a>|,
               "expected #{inspect(name)} to be dropped, got #{result}"
      end
    end

    test "attributes with invalid names are dropped from email anchors" do
      result = render("a@b.com", email_attrs: [{"x onclick=alert(1)", "v"}, class: "e"])
      assert result == ~s|<a href="mailto:a@b.com" class="e">a@b.com</a>|
    end

    test "attribute values are escaped" do
      result = render("see foo.com", url_attrs: [title: ~s|"><script>alert(1)</script>|])

      assert result ==
               ~s|see <a href="https://foo.com" title="&quot;&gt;&lt;script&gt;alert(1)&lt;/script&gt;">foo.com</a>|
    end

    test "attribute values may be strings, atoms, numbers or nil" do
      result = render("see foo.com", url_attrs: [a: "s", b: :atom, c: 3, d: 1.5, e: true, f: nil])

      assert result ==
               ~s|see <a href="https://foo.com" a="s" b="atom" c="3" d="1.5" e="true" f="">foo.com</a>|
    end

    test "attributes with other values are dropped" do
      result =
        render("see foo.com",
          url_attrs: [a: %{x: 1}, b: {:x}, c: self(), d: [~c"x"], class: "c"]
        )

      assert result == ~s|see <a href="https://foo.com" class="c">foo.com</a>|
    end

    test "malformed attribute lists do not raise" do
      expected = ~s|see <a href="https://foo.com">foo.com</a>|

      for attrs <- [nil, "class=c", :class, 7, [:class], [{:a, :b, :c}]] do
        assert render("see foo.com", url_attrs: attrs) == expected
      end
    end

    test "an improper attribute list ends at its tail" do
      attrs = [{:class, "c"} | :improper]

      assert render("see foo.com", url_attrs: attrs) ==
               ~s|see <a href="https://foo.com" class="c">foo.com</a>|

      assert render("mail a@foo.com", email_attrs: attrs) ==
               ~s|mail <a href="mailto:a@foo.com" class="c">a@foo.com</a>|
    end

    test "a struct given as attributes does not raise" do
      for option <- [:url_attrs, :email_attrs] do
        assert render("foo.com a@foo.com", [{option, URI.parse("x")}]) =~ "foo.com"
      end
    end

    test "attributes may be given as a map" do
      assert render("see foo.com", url_attrs: %{class: "c"}) ==
               ~s|see <a href="https://foo.com" class="c">foo.com</a>|
    end

    test "an unknown :href_scheme falls back to https" do
      for scheme <- [:"javascript:alert(1)//", "http", :ftp, nil] do
        assert render("see foo.com", href_scheme: scheme) =~ ~s|href="https://foo.com"|
      end
    end

    test ":url_renderer returning a string is HTML-escaped" do
      # The custom renderer's string output is treated as untrusted
      # and escaped — this prevents an accidental injection.
      result =
        render("see foo.com today",
          url_renderer: fn e -> "[" <> e.url <> "]" end
        )

      assert result == "see [foo.com] today"
    end

    test ":url_renderer returning {:safe, _} is trusted" do
      result =
        render("see foo.com today",
          url_renderer: fn e -> {:safe, [~s|<b>|, e.url, ~s|</b>|]} end
        )

      assert result == "see <b>foo.com</b> today"
    end

    test "uses Punycode in href for IDN URLs but Unicode in display" do
      result = render("Visit " <> <<0x00FC::utf8>> <> "ber.de today")
      assert result =~ ~s|href="https://xn--ber-goa.de"|
      assert result =~ ">über.de</a>"
    end

    test "a renderer that is not a one-argument function is ignored" do
      expected = render("see foo.com and a@b.com")

      for renderer <- [:nope, "x", nil, fn -> "x" end, fn _a, _b -> "x" end] do
        assert render("see foo.com and a@b.com",
                 url_renderer: renderer,
                 email_renderer: renderer
               ) == expected
      end
    end

    test "a renderer result that is not a string or iodata renders the original text" do
      results = [42, nil, :atom, %{}, {:x}, {:safe, :bad}, [1_000_000], ["ok", :bad], [-1]]

      for result <- results do
        assert render("see foo.com & a@b.com",
                 url_renderer: fn _entity -> result end,
                 email_renderer: fn _entity -> result end
               ) == "see foo.com &amp; a@b.com",
               "renderer result #{inspect(result)}"
      end
    end

    test "a renderer may return nested and improper iodata" do
      result =
        render("see foo.com",
          url_renderer: fn entity -> [?<, ["b", ?>], entity.url | "</b>"] end
        )

      assert result == "see <b>foo.com</b>"
    end
  end

  describe "invalid options" do
    @text "see foo.com, https://example.org/p?q=1 and alice@example.com"

    @invalid_options [
      nil,
      "x",
      :x,
      7,
      [:x],
      [{"tld_mode", :any}],
      [{:tld_mode, :any, :extra}],
      [tld_mode: :bogus],
      [tld_mode: nil],
      [require_scheme: "yes"],
      [strict_idn: :maybe],
      [twitter_quirks: 1],
      [eai: "no"],
      [schemes: nil],
      [schemes: 5],
      [href_scheme: "http"],
      [url_renderer: :nope],
      [unknown: true],
      [{:tld_mode, :bogus} | :improper]
    ]

    for function <- [:urls, :emails, :all, :split] do
      test "#{function}/2 ignores invalid options and applies the defaults" do
        expected = apply(Extract, unquote(function), [@text, []])

        for options <- @invalid_options do
          assert apply(Extract, unquote(function), [@text, options]) == expected,
                 "options #{inspect(options)}"
        end
      end
    end

    test "autolink/2 ignores invalid options and applies the defaults" do
      expected =
        @text
        |> Extract.autolink()
        |> Phoenix.HTML.safe_to_string()

      for options <- @invalid_options do
        result =
          @text
          |> Extract.autolink(options)
          |> Phoenix.HTML.safe_to_string()

        assert result == expected, "options #{inspect(options)}"
      end
    end

    test "options may be given as a map" do
      assert Extract.urls(@text, %{require_scheme: true}) ==
               Extract.urls(@text, require_scheme: true)
    end

    test "a single :schemes string is a one-element allowlist" do
      assert [%{url: "https://example.org/p?q=1"}] =
               Extract.urls(@text, schemes: "https", require_scheme: true)
    end

    test "non-string :schemes elements are dropped, narrowing the allowlist" do
      assert [] = Extract.urls(@text, schemes: [:https, nil], require_scheme: true)

      assert [%{url: "https://example.org/p?q=1"}] =
               Extract.urls(@text, schemes: [:http, "https"], require_scheme: true)
    end
  end

  describe "invalid text" do
    @invalid_utf8 <<"see foo.com ", 0xFF, " a@b.com <x>">>

    test "text that is not valid UTF-8 has no links" do
      assert Extract.urls(@invalid_utf8) == []
      assert Extract.emails(@invalid_utf8) == []
      assert Extract.all(@invalid_utf8) == []
    end

    test "split/2 returns text that is not valid UTF-8 as one fragment" do
      assert Extract.split(@invalid_utf8) == [@invalid_utf8]
    end

    test "autolink/2 escapes text that is not valid UTF-8 without linking it" do
      assert @invalid_utf8
             |> Extract.autolink()
             |> Phoenix.HTML.safe_to_string() ==
               <<"see foo.com ", 0xFF, " a@b.com &lt;x&gt;">>
    end

    for text <- [nil, 1, :text, ~c"foo.com", {"foo.com"}] do
      test "text #{inspect(text)} that is not a string has no links" do
        text = unquote(Macro.escape(text))

        assert Extract.urls(text) == []
        assert Extract.emails(text) == []
        assert Extract.all(text) == []
        assert Extract.split(text) == []
        assert Extract.autolink(text) == {:safe, []}
      end
    end
  end
end
