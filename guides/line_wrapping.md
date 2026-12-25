# Line wrapping and hyphenation

`Text.Wrap` wraps plain text to a width: for a terminal, an email, a log, a commit message, or any output where you know how wide each piece of text is. It breaks lines only where the Unicode rules allow, chooses the breaks for the whole paragraph rather than line by line, and can hyphenate.

## Quick start

`Text.Wrap.wrap/2` returns the wrapped text, and `Text.Wrap.lines/2` returns its lines. The width is 80 unless you say otherwise.

```elixir
iex> text = "The Earth was demolished to make way for a hyperspace bypass."
iex> Text.Wrap.wrap(text, width: 24)
"The Earth was demolished\nto make way for a\nhyperspace bypass."
iex> Text.Wrap.lines(text, width: 24)
["The Earth was demolished", "to make way for a", "hyperspace bypass."]
```

## Choosing the breaks

Most tools fill each line with as many words as fit and never look back, which can leave a very short line where the next word is long, or a single word on the last line. `Text.Wrap` compares every way to break the paragraph and takes the one whose lines are most even, as TeX does:

```elixir
iex> text = "Line breaking is the process of breaking a section of text into lines so that it fits."
iex> Text.Wrap.lines(text, width: 28, algorithm: :greedy)
["Line breaking is the process", "of breaking a section of", "text into lines so that it", "fits."]
iex> Text.Wrap.lines(text, width: 28)
["Line breaking is the process", "of breaking a section of", "text into lines so that", "it fits."]
```

A change near the end of a paragraph can therefore alter the lines before it. Pass `algorithm: :greedy` when that matters, such as for text kept in version control, or when the output has to match another tool's.

## Hyphenation

Hyphenation is off by default, because an added hyphen changes text that someone may copy or search. It helps most in narrow columns, and in languages with long words:

```elixir
iex> text = "Die Allgemeinen Beförderungsbedingungen der Donaudampfschifffahrtsgesellschaft."
iex> Text.Wrap.lines(text, width: 24, language: :de)
["Die Allgemeinen", "Beförderungsbedingungen", "der", "Donaudampfschifffahrtsgesellschaft."]
iex> Text.Wrap.lines(text, width: 24, language: :de, hyphenate: true)
["Die Allgemeinen Beför-", "derungsbedingungen der", "Donaudampfschifffahrts-", "gesellschaft."]
```

The `:language` option chooses the patterns. American English, German, French, Spanish, Italian, Dutch and Portuguese are built in, and about 75 more languages can be loaded; see `Text.Hyphenation`. Text in a language without patterns is wrapped without hyphenation, with no error.

Each hyphen counts against a line, so one is added only where it makes the lines clearly more even, and rarely on two lines in a row. With `algorithm: :greedy` a hyphen is added wherever part of a word fits, which gives many more.

URLs, email addresses, paths, identifiers and words with digits in them are never hyphenated.

### Soft hyphens

A soft hyphen (U+00AD) marks a place where a word may be broken. It is always used, whether or not `:hyphenate` is given, and becomes a hyphen when the line ends there. Use it for a word the patterns get wrong, since a word that has one is not hyphenated anywhere else:

```elixir
iex> Text.Wrap.lines("a hyper\u00ADspace bypass", width: 8)
["a hyper-", "space", "bypass"]
```

## Newlines and paragraphs

By default each newline in the text is kept, so lists, headings and blank lines stay as they are, and each line is wrapped on its own. To wrap text that has been wrapped before, use `newlines: :reflow`, which joins the lines of each paragraph first. Blank lines separate paragraphs and are kept:

```elixir
iex> text = "The Earth was\ndemolished.\n\nMostly\nharmless."
iex> Text.Wrap.lines(text, width: 30)
["The Earth was", "demolished.", "", "Mostly", "harmless."]
iex> Text.Wrap.lines(text, width: 30, newlines: :reflow)
["The Earth was demolished.", "", "Mostly harmless."]
```

Reflowing cannot tell a hyphen that was added from one that belongs to the word, so `hyper-` and `space` on two lines become `hyper- space`. Keep the original text if you will want to wrap it again.

## Indents

`:indent` goes before the first line of each paragraph and `:hanging_indent` before its other lines. Both count towards the width. Together they make a list item, and the same string for both makes a quotation or a comment:

```elixir
iex> text = "The Earth was demolished to make way for a hyperspace bypass."
iex> Text.Wrap.lines(text, width: 24, indent: "* ", hanging_indent: "  ")
["* The Earth was", "  demolished to make", "  way for a hyperspace", "  bypass."]
iex> Text.Wrap.lines(text, width: 24, indent: "# ", hanging_indent: "# ")
["# The Earth was", "# demolished to make", "# way for a hyperspace", "# bypass."]
```

## Words wider than the line

A word that does not fit on a line stays whole on a line of its own, since a broken URL is of no use to anyone. Where nothing may be wider than the line, such as in a table cell, use `overflow: :break`:

```elixir
iex> Text.Wrap.lines("id 9f6069d9e990eec4e49ec873", width: 10)
["id", "9f6069d9e990eec4e49ec873"]
iex> Text.Wrap.lines("id 9f6069d9e990eec4e49ec873", width: 10, overflow: :break)
["id", "9f6069d9e9", "90eec4e49e", "c873"]
```

## Measuring text

The width is in terminal columns by default, measured by `Unicode.String.display_width/1`. Most characters take one column; Chinese and Japanese characters and most emoji take two, and an accent on a letter takes none:

```elixir
iex> Text.Wrap.lines("日本語の文章です。", width: 8)
["日本語の", "文章で", "す。"]
```

Some East Asian terminals give two columns to characters such as `±` and `①` as well. For those, use `measure: &Unicode.String.display_width(&1, ambiguous: :wide)`.

To wrap for a proportional font, or in any other unit, pass a function that returns the width of a string. `:width` is then in the same unit, and may be a fraction:

```elixir
iex> widths = %{"i" => 0.25, "l" => 0.25, "m" => 0.85, "w" => 0.75, " " => 0.3}
iex> measure = fn string ->
...>   string
...>   |> String.graphemes()
...>   |> Enum.map(&Map.get(widths, &1, 0.5))
...>   |> Enum.sum()
...> end
iex> Text.Wrap.lines("ill will mums mow", width: 3.5, measure: measure)
["ill will", "mums", "mow"]
```

Here `ill will` fits on a line and `mums mow`, with as many letters, does not. Words and the spaces between them are measured separately and their widths added, so kerning between a word and a space is not counted.

## Other languages

* **Chinese and Japanese** are broken between characters, with closing punctuation kept off the start of a line. Joining lines with `newlines: :reflow` adds no space between two of their characters.

* **Thai, Lao, Khmer and Burmese** are broken between words with a dictionary. Run `mix unicode.string.download.dictionaries` first; without it, a run of text in these languages is treated as one word.

* **Arabic and Hebrew** are broken in the same way as English. The lines are in the order the text is stored, and whatever displays them puts the characters in visual order.

## Limitations

* **Plain text only.** HTML tags, Markdown and terminal colour codes are measured and broken as if they were text. Wrap the text first and add the markup afterwards.

* **No justification.** Lines are left ragged; spaces are never added to make them equal.

* **Spelling never changes at a break.** Dutch writes `omaatje` as `oma-tje` across two lines, for example, which the hyphenation patterns cannot express.

* **Tabs become one space**, because the width of a tab depends on where it falls.
