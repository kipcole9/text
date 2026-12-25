# Text

Text and language processing for Elixir: language identification, sentiment analysis, named-entity recognition, extraction, segmentation, spelling, search ranking, word clouds and more. It is written in Elixir and runs in the BEAM, with neural models available through optional dependencies.

## Features

* **Language identification** ([`Text.Language.Classifier.Fasttext`](https://hexdocs.pm/text/Text.Language.Classifier.Fasttext.html)) — pure-Elixir port of fastText's `lid.176`, 176 languages, validated bit-for-bit against the reference. ~100 µs per prediction with EXLA.

* **Sentiment analysis** ([`Text.Sentiment`](https://hexdocs.pm/text/Text.Sentiment.html)) — multilingual AFINN lexicons (104 languages + emoji) or XLM-RoBERTa via Bumblebee.

* **Part-of-speech tagging** ([`Text.POS`](https://hexdocs.pm/text/Text.POS.html)) — via Bumblebee, English by default.

* **Named-entity recognition** ([`Text.NER`](https://hexdocs.pm/text/Text.NER.html)) — via Bumblebee, multilingual (10 high-resource languages).

* **Readability** ([`Text.Readability`](https://hexdocs.pm/text/Text.Readability.html)) — Flesch, Flesch-Kincaid, Gunning-Fog, SMOG, ARI, Coleman-Liau, LIX, Dale-Chall, Spache.

* **PII detection and redaction** ([`Text.PII`](https://hexdocs.pm/text/Text.PII.html)) — emails, phones, IBANs, Luhn-validated credit cards, SSNs, IPv4/IPv6, URLs.

* **URL & email extraction** ([`Text.Extract`](https://hexdocs.pm/text/Text.Extract.html)) — twitter-text-quality extraction with full UTS #46 IDNA, IANA TLD validation, and UTS #39 checks against homograph attacks. `urls/2`, `emails/2`, `all/2` for structured records; `split/2` and `autolink/2` (returns `Phoenix.HTML.safe()`) for rendering.

* **Pipeline cleaning** ([`Text.Clean`](https://hexdocs.pm/text/Text.Clean.html)) — HTML/entity strip, mojibake repair, NFC/NFKC normalization, diacritic folding.

* **Truecasing** ([`Text.Truecase`](https://hexdocs.pm/text/Text.Truecase.html)) — sentence-aware case restoration for ALL-CAPS or lowercased text.

* **Emoji** ([`Text.Emoji`](https://hexdocs.pm/text/Text.Emoji.html)) — detect, count, strip, convert to/from `:short_name:` form, and per-emoji sentiment scoring (Kralj Novak et al. 2015).

* **Edit distance** ([`Text.Distance`](https://hexdocs.pm/text/Text.Distance.html)) — Levenshtein, Damerau-Levenshtein, Hamming, Jaro, Jaro-Winkler.

* **N-gram set similarity** ([`Text.Distance`](https://hexdocs.pm/text/Text.Distance.html)) — Jaccard, Sørensen-Dice, Tanimoto, cosine over character n-grams.

* **Set similarity** ([`Text.Similarity`](https://hexdocs.pm/text/Text.Similarity.html)) — Jaccard, Dice, overlap, cosine over arbitrary token sets.

* **Phonetic encoding** — [`Soundex`](https://hexdocs.pm/text/Text.Phonetic.Soundex.html), [`Metaphone`](https://hexdocs.pm/text/Text.Phonetic.Metaphone.html), [`NYSIIS`](https://hexdocs.pm/text/Text.Phonetic.NYSIIS.html), [`Cologne`](https://hexdocs.pm/text/Text.Phonetic.Cologne.html) (German), [`DoubleMetaphone`](https://hexdocs.pm/text/Text.Phonetic.DoubleMetaphone.html), each with `match?/2` for direct equality.

* **Slugification** ([`Text.Slug`](https://hexdocs.pm/text/Text.Slug.html)) — locale-aware Unicode folding with cross-script transliteration.

* **Segmentation** ([`Text.Segment`](https://hexdocs.pm/text/Text.Segment.html)) — UAX #29 word/sentence boundaries with CLDR abbreviation suppressions.

* **Syllable counting** ([`Text.Syllable`](https://hexdocs.pm/text/Text.Syllable.html)) — vowel-group heuristic with an exceptions table.

* **Hyphenation** ([`Text.Hyphenation`](https://hexdocs.pm/text/Text.Hyphenation.html)) — Knuth-Liang patterns; bundled `en-us`, `de-1996`, `fr`, `es`, `it`, `nl`, `pt`, with on-demand fetching for ~80 more from hyph-utf8.

* **Line wrapping** ([`Text.Wrap`](https://hexdocs.pm/text/Text.Wrap.html)) — wraps plain text to a width at Unicode line breaks, choosing the breaks for the whole paragraph as TeX does, with optional hyphenation.

* **Spell correction** ([`Text.Spell`](https://hexdocs.pm/text/Text.Spell.html)) — Norvig-style edit-distance suggestions backed by `Text.WordFreq`.

* **Lemmatization** ([`Text.Lemma`](https://hexdocs.pm/text/Text.Lemma.html)) — dictionary-driven, ~41k bundled English pairs; ~20 more languages auto-downloadable from michmech via `mix text.download_lemma_data`.

* **Word frequencies** ([`Text.WordFreq`](https://hexdocs.pm/text/Text.WordFreq.html)) — bundled top-30,000 frequencies for `en`, `de`, `fr`, `es`, `it`, `nl`, `pt` with `frequency`, `zipf`, `rank`, `top`.

* **English inflection** ([`Text.Inflect.En`](https://hexdocs.pm/text/Text.Inflect.En.html)) — `pluralize/2` and `singularize/2`, modern and classical modes.

* **N-grams and word counts** ([`Text.Ngram`](https://hexdocs.pm/text/Text.Ngram.html), [`Text.Word`](https://hexdocs.pm/text/Text.Word.html)) — character n-grams and word frequencies of a string or stream.

* **TF-IDF and BM25** ([`Text.IR`](https://hexdocs.pm/text/Text.IR.html)) — indexed corpus with scoring and top-K search.

* **Collocation extraction** ([`Text.Collocation`](https://hexdocs.pm/text/Text.Collocation.html)) — bigrams ranked by frequency, PMI, or log-likelihood.

* **Concordance** ([`Text.KWIC`](https://hexdocs.pm/text/Text.KWIC.html)) — keyword-in-context lookup.

* **Word embeddings** ([`Text.Embedding`](https://hexdocs.pm/text/Text.Embedding.html)) — load fastText `.vec` files, then cosine similarity, nearest neighbours, and analogies.

* **Word clouds** ([`Text.WordCloud`](https://hexdocs.pm/text/Text.WordCloud.html)) — multilingual keyword extraction (six scoring backends) plus spiral layout and SVG rendering.

* **Extractive summarization** ([`Text.Summarize`](https://hexdocs.pm/text/Text.Summarize.html)) — TextRank and LexRank over Jaccard sentence graphs.

* **Stopwords** ([`Text.Stopwords`](https://hexdocs.pm/text/Text.Stopwords.html)) — bundled lists for ~60 languages from [stopwords-iso](https://github.com/stopwords-iso/stopwords-iso).

## Supported Elixir and OTP versions

Text requires **Elixir 1.17+** and **Erlang/OTP 26+**.

## Installation

Add `text` to your dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:text, "~> 1.1"}
  ]
end
```

Language identification needs the `lid.176.bin` model, which is not part of the package. Fetch it once:

```bash
mix text.download_lid176
```

For production, [`mix text.download_models`](https://hexdocs.pm/text/Mix.Tasks.Text.DownloadModels.html) fetches that file and the default Hugging Face models of the Bumblebee-backed modules, so that no first call has to download anything.

### Starting Text in your own supervision tree

`text` starts one process, `Text.Cache`, which owns the ETS table that holds the word-frequency, lemma and hyphenation tables loaded on first use, the emoji and truecasing entries added at runtime, and the Bumblebee servings. The `:text` application starts it under its own supervisor, so nothing more is needed.

To own the supervision yourself, set the dependency to `runtime: false` so the `:text` application is not started, and list `Text.Cache` in your own tree:

```elixir
# mix.exs
{:text, "~> 1.1", runtime: false}

# lib/my_app/application.ex
children = [
  Text.Cache
]
```

`text` has no start-order dependency on other applications. Without `Text.Cache` running every function still works, loading tables and building servings on each call, except `Text.Emoji.add_emoji/1`, `Text.Truecase.add_terms/1` and the `load_language` forms that register a table under a name, which return an error.

## Quick start

```elixir
iex> Text.Sentiment.label("J'adore ce livre.", language: :fr)
:positive

iex> Text.Spell.correct("recieve")
"receive"

iex> Text.Slug.slugify("Crème Brûlée à la carte")
"creme-brulee-a-la-carte"

iex> Text.Distance.levenshtein("kitten", "sitting")
3

iex> Text.Wrap.wrap("The quick brown fox jumps over the lazy dog.", width: 16)
"The quick brown\nfox jumps over\nthe lazy dog."

iex> text = "The quick brown fox jumps over the lazy dog. The dog sleeps."
iex> [top | _rest] = Text.WordCloud.terms(text, language: :en, scoring: :frequency)
iex> top
%{term: "dog", count: 2, kind: :word, weight: 1.0}
```

With the language identification model downloaded:

```elixir
path = Application.app_dir(:text, "priv/lid_176/lid.176.bin")
{:ok, model} = Text.Language.Classifier.Fasttext.ModelLoader.load(path)

Text.Language.Classifier.Fasttext.classify("Hola, ¿cómo estás?", model)
#=> {:ok, "es"}
```

A word cloud, from text to an SVG file:

```elixir
svg =
  text
  |> Text.WordCloud.terms(language: :en)
  |> Text.WordCloud.Layout.layout(width: 800, height: 600, rotations: :radial)
  |> Text.WordCloud.SVG.render(width: 800, height: 600)

File.write!("cloud.svg", svg)
```

## Optional dependencies

The package works without any optional deps. Adding them enables progressively heavier capabilities:

| Dependency | Enables |
|---|---|
| [`:exla`](https://hex.pm/packages/exla) | Order-of-magnitude faster inference for Fasttext and the Bumblebee-backed modules. Strongly recommended in production. |
| [`:bumblebee`](https://hex.pm/packages/bumblebee) | Neural sentiment, POS, NER, and the KeyBERT word-cloud backend. |
| [`:localize`](https://hex.pm/packages/localize) | CLDR-canonical locale resolution (`fr-Latn-CA`, `zh-Hans-CN`) and `Localize.LanguageTag` input shapes. |
| [`:color`](https://hex.pm/packages/color) | `Color.Palette.Tonal` and `Theme` palettes for SVG word-cloud rendering. |
| [`:text_stemmer`](https://hex.pm/packages/text_stemmer) | Snowball stemming (~30 languages) for word-cloud morphological-variant consolidation. |

Calls that need a missing optional dep raise with installation instructions; the rest of the package keeps working.

Every public function that takes a `:language` (or `:locale`) accepts an atom (`:fr`), a string (`"fr"`, `"fr-CA"`, `"zh-Hans-CN"`), or a `Localize.LanguageTag` struct (when `:localize` is loaded). See [`Text.Language`](https://hexdocs.pm/text/Text.Language.html) for the normalisation helpers.

## Documentation

* **[Text classification](https://hexdocs.pm/text/text_classification.html)** — setting up language identification, `detect/3`, CLDR locales, Simplified and Traditional Chinese, and performance.

* **[Sentiment analysis](https://hexdocs.pm/text/sentiment.html)** — the lexicon and Bumblebee backends, custom lexicons, thresholds and production use.

* **[Part-of-speech tagging and named-entity recognition](https://hexdocs.pm/text/pos_ner.html)** — setup, tag sets, downloading models ahead of time and named servings.

* **[Keyword-in-context concordance](https://hexdocs.pm/text/kwic.html)** — `Text.KWIC.concordance/3`, formatting and usage patterns.

* **[Line wrapping and hyphenation](https://hexdocs.pm/text/line_wrapping.html)** — choosing the breaks, hyphenation, reflowing, indents and measuring text.

* **[Word clouds](https://hexdocs.pm/text/word_clouds.html)** — six scoring backends, layouts, palettes and SVG rendering.

* **[Changelog](https://hexdocs.pm/text/changelog.html)** — what changed in each release.

The full reference is on [HexDocs](https://hexdocs.pm/text).

## License

Text is under the Apache License 2.0; the data it bundles is under the Apache 2.0, MIT, BSD 3-Clause, CC-BY-SA 4.0 and ODbL 1.0 licences and similar terms, all listed with their sources in [LICENSE.md](https://github.com/kipcole9/text/blob/v1.1.0/LICENSE.md).
