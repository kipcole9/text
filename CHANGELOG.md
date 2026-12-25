# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [1.2.0] — 2026-12-26

### Added

* `Text.Wrap.wrap/2` and `lines/2` — wrap plain text to a width, choosing the line breaks for the whole paragraph. Options include `:hyphenate`, `:algorithm`, `:newlines`, `:overflow`, `:indent`, `:hanging_indent` and `:measure`.

### Changed

* `unicode_string` 2.5 or later is required, for the display width that `Text.Wrap` measures by default.

### Fixed

* `Text.Hyphenation` gives a word the same break points in every Unicode normalization form. Decomposed words, such as French `représentation` in NFD, were broken in the wrong places.

* `Text.Hyphenation` breaks words correctly in Hindi, Tamil, Thai and other scripts with combining marks. Points now count graphemes, and a break never separates a letter from its marks.

* `Text.Hyphenation` reads the patterns of Norwegian Bokmål and Nynorsk, which are in a file that theirs include, and all those of Esperanto, which are written as TeX macros.

* `Text.Hyphenation` uses the minima for typesetting where a pattern file has others too, which changes Afrikaans, Albanian, Czech, Sanskrit, Serbo-Croatian and Swedish. No bundled language is affected.

## [1.1.0] — 2026-12-26

### Added

* `Text.Cache` — a supervised ETS cache, started by the new `:text` application, for the language tables, runtime emoji and truecasing entries and Bumblebee servings. A host can own it instead with `runtime: false`.

* `Text.Extract.Script.safe_host?/2` — whether every label of a host passes the UTS #39 checks of `Unicode.IDNA.Security`, as browsers decide whether to show it in Unicode.

* `:strict_idn` accepts a keyword list of the `:restriction_level` and `:allowed_confusable_scripts` options of `safe_host?/2`, so `strict_idn: [allowed_confusable_scripts: [:cyrillic]]` keeps `рус.рф`. `true` is the same as `[]`.

### Changed

* Nothing writes `:persistent_term` at runtime any more, which forced a node-wide garbage collection on every new language, serving or added entry. Tables are kept in `Text.Cache` one row per entry, and a language with no data is remembered as missing for a minute.

* `Text.Emoji.add_emoji/1`, `Text.Truecase.add_terms/1` and the `load_language/2` forms that register a named table return `{:error, %RuntimeError{}}` when `Text.Cache` is not running.

* `:strict_idn` now checks each host label with `safe_host?/2` instead of the whole host with `single_script?/1`, so `ελλάδα.gr` is accepted and a spoof written as `xn--80ak6aa92e.com` is refused. Requires `unicode_idna ~> 0.3`.

* The optional `color` dependency may be 0.12, 0.13 or 1.x (`"~> 0.12 or ~> 1.0"`); the lock moves to 1.3.0.

* `LICENSE.md` now lists every third-party source the package carries with its licence, and `mix.exs` declares them all; `priv/stopwords/LICENSE` is folded into it.

* The README and guides are corrected against what the code returns, and the documentation of the YAKE! backend says where it differs from the authors' package.

* Jason is no longer a dependency: `mix text.gen_afinn_lexicons` decodes with Erlang's `:json`. Bumblebee and Credo still bring it in transitively.

* The lock moves to `decimal` 3.2.1, `phoenix_html` 4.4.0 and `yaml_elixir` 2.13.1, clearing three `mix hex.audit` advisories, and to the latest of every other dependency. Text calls none of the affected functions.

* `Text.WordFreq` takes its English counts from FrequencyWords (OpenSubtitles 2018), like the other languages, because the previous list had no stated data licence. English counts, ranks and Zipf scores change, and with them `Text.Spell` suggestions.

### Fixed

* `Text.POS` recognises the labels of its own default model, which it did not: proper nouns and prepositions came back as `:unknown`. Universal Dependencies and Penn Treebank labels now give the same tags.

* `Text.POS.tag/2` returns one entry for each word, in the case of the text, as documented. Neighbouring words with the same tag were joined into one entry in lower case.

* `Text.Data.fetch/3` returns an error instead of raising for invalid arguments, or when the cache directory cannot be created.

* `Text.POS`, `Text.NER`, `Text.Sentiment.Backends.Bumblebee` and the KeyBERT word-cloud backend accept the name of a running `Nx.Serving` as `:serving`, as documented; it raised before.

* The same four modules no longer raise on invalid input, or when a model cannot be loaded or run: they return an empty or neutral result and log the reason as a warning.

* The docs named the wrong licence for some bundled data: the FrequencyWords lists and the Emoji Sentiment Ranking are CC-BY-SA 4.0, and the translated AFINN lists are MIT.

* `Text.Readability.dale_chall/2` and `Text.Readability.spache/2` counted 46 Dale-Chall easy words (such as "above" and "absent") and ten Spache contractions as hard, because of trailing spaces and `can\t`-style entries in the bundled lists. Both lists are cleaned, and "can’t" now matches "can't".

* `Text.Sentiment.Lexicons.AFINN` no longer carries the `ErrorWithTranslation` and `ErrorUndefined` keys that the upstream machine translation left in 53 language lexicons.

* `:strict_idn` now applies the UTS #39 host check to email addresses as well as URLs, so `bob@xn--80ak6aa92e.com` is refused with `:mixed_script`, a new `Text.Extract.Email` reason.

* `Text.Extract.autolink/2` no longer writes `:url_attrs` and `:email_attrs` names unchecked, which allowed markup injection: invalid names, and values that are not strings, atoms or numbers, are dropped, and an improper list ends at its tail. An unknown `:href_scheme` now falls back to `https`.

* Invalid or unknown options no longer make `Text.Extract`, `Text.Extract.Scanner.scan/2`, `Text.Extract.Url.validate/3` or `Text.Extract.Email.validate/3` raise; they are ignored and the defaults apply. An `autolink/2` renderer that is not a one-argument function is ignored, and one returning anything but a string or iodata renders the entity's text.

* Text that is not valid UTF-8, or not a string, no longer makes `Text.Extract`, `Scanner.scan/2` or `Link.shrink/1` raise: it has no links. `Url.validate/3` and `Email.validate/3` return `{:error, :invalid_input}` for such a candidate or a malformed span.

* `Text.Extract.Escape.minimal/1` keeps escapes that are not valid UTF-8 escaped instead of decoding them as Latin-1, escapes raw invalid bytes, and returns `""` for bad input. `Text.Extract.Twitter.apply/2` passes errors through and returns `{:error, :invalid_input}` for a malformed record.

* `Text.Language.Classifier.Fasttext.Dictionary.decode/1` returns `{:error, {:unknown_entry_type, byte}}` for an entry type other than word or label, as documented, instead of raising.

* `Text.Segment`, `Text.Ngram`, `Text.Word` and `Text.pluralize_noun/2` no longer raise on text that is not a valid UTF-8 string, on invalid options or on a bad n-gram size: they return `[]`, `%{}`, `""` or `0`. `Segment.stream/2` without a valid `:break` returns `[]` instead of raising `KeyError`.

* `Text.Clean`, `Text.Slug`, `Text.Truecase` and `Text.PII` return `""` or `[]` for text that is not a valid UTF-8 string and ignore invalid options. `strip_html/1` no longer raises on a surrogate entity such as `&#55296;`, and a `:placeholder` function returning a non-string gets the default placeholder.

* `Text.Spell`, `Text.WordFreq`, `Text.Lemma` and `Text.Hyphenation` return their empty values for invalid input, and a language with no data is an empty table instead of raising `ArgumentError`. Their `load_language` functions return `{:error, exception}` rather than raising.

* `Text.Sentiment`, `Text.Stopwords`, `Text.Collocation`, `Text.KWIC`, `Text.IR` and `Text.Inflect.En` return their empty values for invalid input and ignore invalid options; an unknown language falls back to English (Sentiment) or an empty set (Stopwords) instead of raising.

* `Text.WordCloud`, its backends, `Layout`, `SVG` and `Text.Embedding` return their empty values for invalid input and ignore invalid options. An unknown `:scoring`, an empty reference corpus or an unsupported `:stem` language now takes the default instead of raising.

* `Text.WordCloud.SVG.render/2` no longer writes unchecked colours, sizes or `:font_weight` into attributes, which allowed markup injection: invalid colours are dropped or take the default.

* `Text.Language.Classifier.Fasttext` and its modules return `{:error, :invalid_input}`, `[]` or another empty value for invalid input instead of raising. A model with no subwords (`maxn` 0) or a loss without inference no longer raises, and `ModelLoader` rejects out-of-range args and an inconsistent dictionary.

* YAKE and TextRank take linear time in the length of a sentence (32,000 tokens: 2.5 s to 0.14 s), and `Layout.layout/2` tries at most 100,000 spiral positions per term.

* `Text.Sentiment.Lexicon.score/3` and `Text.KWIC.concordance/3` take linear time: scoring 32,000 tokens drops from 850 ms to 80 ms.

* `Text.Spell` (above 20 graphemes) and `Text.Hyphenation` (above 128 codepoints) leave over-long words unchanged instead of running for seconds, and `Text.Spell` resolves its frequency table once per call, which makes correction 2–6 times faster.

* `Text.Distance` returns `nil` for an argument that is not a valid UTF-8 string, and `hamming/2` returns `nil` for strings of unequal length instead of raising `ArgumentError`. Their specs now include `nil`.

* `Text.Similarity` returns `0.0`, and `Text.Phonetic` encoders `""` (or `{"", ""}`) and `false`, for invalid input; invalid `:n`, `:max_length`, `:prefix_scale` and `:max_prefix_length` values take the default.

* `Text.Readability`, `Text.Syllable` and `Text.Summarize` return `0.0`, `0`, `""` or `[]` for invalid text or a malformed statistics map, and ignore invalid options. `Summarize.scores/2` no longer raises `ArithmeticError` on text with no sentences, and an unknown `:language` or `:algorithm` falls back instead of raising `ArgumentError`.

* `Text.Emoji` returns `[]`, `0`, `false`, `""` or `nil` for text that is not a valid UTF-8 string, and ignores an invalid or empty `:delimiter`. `add_emoji/1` ignores entries that are not strings or atoms instead of raising.

* `Text.Slug.slugify/2` inserts its `:separator` as written; a separator such as `"\\1"` was read as a back-reference to the matched text.

* `Text.Language.normalize/1` and `to_locale_string/1` return `:und` / `"und"` for `nil` and unrecognised input instead of `nil`, `"nil"` or raising, so sentiment results report `:und` for a malformed `:language`.

## [1.0.0] — 2026-09-20

First stable release. No functional change from the unreleased 0.7 series; the version bump signals API stability across the surface documented in the README and guides.

### Breaking changes

* Link detection now follows [UTS #58](https://www.unicode.org/reports/tr58/) instead of the twitter-text rules; pass `twitter_quirks: true` to `urls/2`, `emails/2`, `all/2` or `split/2` for the previous behaviour. `Text.Extract.Boundary` is removed, superseded by `Text.Extract.Link`.

* Predicate helpers in `Text.Inflect.En`, `.Pluralize` and `.Singularize` are renamed from `is_foo/n` to `foo?/n` (e.g. `is_pronoun/2` → `pronoun?/2`); stdlib guards are untouched. The data-returning `Text.Inflect.En.Helpers.is_ides/0` becomes `ides_pattern/0`.

### Enhancements

* The `:unicode` dependency requirement is `~> 2.2`, based upon Unicode 18.

* Adds `Text.Extract.Link`, implementing UTS #58 §3.5.1 termination against the full Unicode repertoire — 65 bracket pairs and 129 ranges of soft terminators, against the 4 pairs and 7 characters handled before.

* Adds `Text.Extract.Escape`, implementing UTS #58 §4.1 minimal escaping, which rewrites a URL into its most readable form without changing where link detection ends it. `minimal/1` accepts either a serialised URL or a keyword list of already-parsed parts, the latter for when a syntax character is data rather than structure.

* Adds `mix text.download_uts58` to vendor the UTS #58 conformance suites into `test/fixtures/uts58/`, with `--release`, `--into`, `--diff` and `--dry-run`. Both suites run as part of the test suite and pass in full.

* URL detection now accepts hosts and paths that are wholly non-ASCII, all four UTS #46 label separators (so `普遍适用测试。我爱你` is a two-label host), hosts carrying an explicit root label (`foo.example.com./path`), and `mailto:` addresses. Script-internal punctuation such as the Tibetan tsheg is accepted in host labels, since UTS #46 processing validates the host afterwards.

### Bug fixes

* `mix text.download_tlds`, `text.download_lemma_data` and `text.download_lid176` no longer crash when run without `--force`. `not options[:force]` raised an `ArgumentError` on the `nil` the option parser supplies when a boolean switch is absent, which made the up-to-date path unreachable.

* `Text.Slug.slugify/2` expectations updated for `unicode_transform` 1.1.0, which now emits a separator between Pinyin syllables as ICU does, so `北京` slugifies to `bei-jing`.


## [0.6.2] — 2026-07-09

### Bug Fixes

* `Text.PII` — move the detector regexes out of a module attribute into a private function so the module compiles on Erlang/OTP 28, which no longer allows compiled regexes to be persisted in module attributes. Thanks to @ju1m for the PR. Closes #4.

* `Text.Sentiment` lexicon backend now scores the content word inside Romance-language elisions (`j'adore` → `adore`, `l'amour` → `amour`, `dell'arte`), which UAX #29 keeps as a single token. English contractions (`won't`, `it's`) are left intact; disable with `elision: false`.

## [0.6.1] — 2026-05-04

### Bug Fixes

* Fix CI and `:json_polyfill` config on OTP 26.

## [0.6.0] — 2026-05-04

### Added

* `Text.Extract` — twitter-text-quality URL and email extraction with full UTS #46 IDNA, IANA TLD validation, and UTR #39 single-script defence against homograph attacks. Public API is `urls/2`, `emails/2`, `all/2`, `split/2`, and `autolink/2`; options include `:require_scheme`, `:tld_mode`, `:eai`, `:strict_idn`, and `:twitter_quirks`.

* `Text.Extract.split/2` — splits text into an interleaved list of plain-string fragments and validated entity maps, byte-for-byte round-trippable to the original. The building block for custom rendering of extracted URLs/emails into anchors, mentions, badges, or link-preview cards.

* `Text.Extract.autolink/2` — wraps URLs and emails in HTML `<a>` anchors, returning `Phoenix.HTML.safe()` for drop-in Phoenix template use. Display text preserves the original Unicode (`bücher.de`); the `href` uses Punycode (`xn--bcher-kva.de`).

* `mix text.download_tlds` — refreshes the bundled IANA TLD list at `priv/extract/tlds.txt`. `--diff` previews added/removed entries; `--force` overwrites unconditionally.

* `Text.WordCloud.to_d3_cloud/2` — adapts `terms/2` output into the `[%{text, size}, …]` shape consumed by [d3-cloud](https://github.com/jasondavies/d3-cloud). Supports `:linear` (default) and `:sqrt` sizing; shares the `:font_size_range` vocabulary with `Text.WordCloud.Layout`.

## [0.5.0] — 2026-05-02

### Added

* `Text.Phonetic.NYSIIS` — New York State Identification and Intelligence System phonetic encoding (Taft, 1970). Designed as a Soundex successor for English personal-name matching; produces pronounceable letter codes rather than digits and is more discriminating than Soundex on common name variations.

* `Text.Phonetic.Cologne` — Kölner Phonetik (Postel, 1969), the German-language counterpart to Soundex. Optimized for German spelling variants — `Müller` / `Mueller` / `Muller` and `Meyer` / `Mayer` / `Maier` / `Meier` collapse to single codes.

* `Text.Phonetic.DoubleMetaphone` — Lawrence Philips' Double Metaphone (2000), the de-facto standard for fuzzy English-name matching with non-Anglo origins. Returns a `{primary, alternate}` code pair so the same Anglicised name can match across multiple plausible pronunciations (e.g. `Smith` ↔ `Schmidt`, `Catherine` ↔ `Katherine`). Handles Germanic, Italian, Spanish, French, Greek, and Slavic patterns.

* `match?/2` (and `match?/3` where options apply) on every `Text.Phonetic.*` module for direct equality comparison without manual `encode/2 == encode/2` boilerplate. `Text.Phonetic.DoubleMetaphone.match?/3` checks all four primary/alternate combinations.

* `Text.Clean.unaccent/1` — strip diacritics and fold non-decomposable Latin letters (`Þ` → `Th`, `ß` → `ss`, `Æ` → `AE`, `ł` → `l`, `đ` → `d`) by delegating to `Unicode.Transform.LatinAscii.transform/1`. Also exposed as the `:unaccent` option on `Text.Clean.clean/2`.

* `Text.Distance` gains four set-based similarity metrics over character n-grams: `jaccard/3`, `sorensen_dice/3`, `tanimoto/3` (alias for `jaccard/3`), and `cosine/3`. All accept an `:n` option for configurable shingle size (default 2). Operate at the grapheme level for Unicode correctness.

* `Text.Inflect.En.singularize/2` and `Text.Inflect.En.singularize_noun/2` — invert the existing pluralizer. Combines reverse lookup of Conway's irregular tables, explicit suffix rules for unambiguous English plural forms (`-ies`, `-shes`/`-ches`/`-xes`/`-zes`/`-sses`), small whitelists for Greek-derived `-is`/`-es` plurals (`analyses → analysis`) and English `-us` plurals (`geniuses → genius`), and a `pluralize/2` round-trip search to validate other candidates.

* `Text.Readability.dale_chall/2` and `Text.Readability.spache/2` — the two classic word-list readability indices, backed by bundled easy-words lists in `priv/readability/` (Dale-Chall 2,949 words, Spache 1,063 words; both sourced from the MIT-licensed `py-readability-metrics` distribution of the public-domain originals). `statistics/2` now also returns `:difficult_words` and `:unfamiliar_words` counts.

* `Text.Hyphenation` bundles six additional language packs: `de-1996`, `fr`, `es`, `it`, `nl`, `pt`. All loaded at compile time with zero I/O, joining the existing `en-us` pack. Source: hyph-utf8 upstream; per-file licenses (MIT/X11/BSD/LPPL) are preserved in each `.tex` header.

* `Text.WordFreq` bundles six additional frequency tables at the same top-30,000 cap as English: `de`, `fr`, `es`, `it`, `nl`, `pt`. Source: Hermit Dave's MIT-licensed [FrequencyWords](https://github.com/hermitdave/FrequencyWords) OpenSubtitles 2018 corpus.

* `Text.Emoji.sentiment/1` and `Text.Emoji.text_sentiment/1` — per-emoji and aggregate sentiment scoring backed by the bundled Emoji Sentiment Ranking v1.0 (Kralj Novak et al., 2015 — CC-BY-SA 3.0; data file at `priv/emoji_sentiment/emoji_sentiment_v1.csv`, ~750 emoji with negative/neutral/positive proportions and an aggregate score in `[-1.0, 1.0]`). Aggregate scoring is occurrence-weighted to match the original paper.

* `mix text.download_lemma_data <lang>...` — fetches lemmatization dictionaries from the michmech upstream into the `Text.Data` cache without requiring the per-app `auto_download_lemma_data` flag. Useful as a build step when shipping a release with the dictionaries pre-warmed. Pass `--list` to see the supported languages; `--force` to refresh.

### Changed

* `Text.Lemma` moduledoc now enumerates the upstream-available languages (~20 languages from the michmech project) and notes that no Dutch (`nl`) dictionary exists upstream. Bundling the non-English dictionaries was evaluated and deferred — the smallest of them (French, 4.7 MB raw) by itself would push the package near hex's 8 MB limit. Use the new `mix text.download_lemma_data` task or set `auto_download_lemma_data: true` to populate the cache.

### Fixed

* `Text.Inflect.En.Helpers.replace_suffix/3` now actually replaces only the trailing suffix instead of all repeated trailing occurrences, fixing cases like `theses` (which previously transformed to `thisis` instead of `thesis` because both `es` occurrences were rewritten). Affects rule output where the suffix repeats inside the base word.

## [0.4.0] — 2026-05-01

### Added

* `Text.Truecase` — case restoration for ALL-CAPS or lowercased text using POS-aware heuristics for proper nouns, acronyms, and sentence starts.

* `Text.Clean` — pipeline-style normalization (whitespace, control characters, smart-quotes, dashes, NFC/NFKC) with a composable `clean/2` API.

* `Text.Emoji` — emoji detection, stripping, and counting. Uses the `:unicode` package's emoji property tables; no external data required.

* `Text.Hyphenation` — Knuth–Liang TeX-pattern hyphenation. Ships en-US patterns (~5k); other languages can be loaded via `Text.Hyphenation.Parser` from any `hyph-*.tex` file.

* `Text.PII` — pattern-based detection and redaction of phone numbers, emails, credit-card-shaped digits, IBANs, IPv4/IPv6, and US SSNs.

* `Text.Spell` — Norvig-style edit-distance spelling suggestions backed by `Text.WordFreq`. Returns ranked candidates with their corpus frequency.

* `Text.Summarize` — extractive summarization via a sentence-graph TextRank with configurable similarity (`:cosine` or `:jaccard`) and target length.

* `Text.Syllable` — English syllable counting using a vowel-group heuristic with override exceptions. Used as the per-word syllable signal feeding `Text.Readability`.

* `Text.Readability` — Flesch, Flesch–Kincaid, Gunning-Fog, SMOG, Coleman–Liau, ARI, and Linsear-Write scores plus a unified `analyze/2` summary.

* `Text.WordFreq` — frequency lookup over a 30k-word English corpus shipped in `priv/wordfreq/en.tsv`. Provides `rank/2`, `frequency/2`, `is_common?/2`, and `top/2`.

* `Text.Lemma` — dictionary-based lemmatization. Ships an en-US table of ~42k inflected→base mappings; `lookup/2` falls back to the input when no entry exists.

* `Text.Inflect.En.Pluralize` and `Text.Inflect.En.Singularize` — English noun inflection covering ~1.6 KLoC of irregular-form rules and exceptions, with `Text.Inflect.En.Helpers` for shared morphology utilities.

* `Text.Sentiment.Lexicons.AFINN` now ships sentiment lexicons for **104 languages** (up from 7), an Emoji Sentiment Ranking 1.0 lexicon (`:emoji`, ~840 entries derived from the upstream corpus and rescaled onto AFINN's −5..+5 integer range), and per-language negator lists (`negators/1`). The seven hand-curated 0.3.0 lexicons (`:en`, `:da`, `:fi`, `:fr`, `:pl`, `:sv`, `:tr`) are preserved unchanged; the other ~95 are upstream machine-translated and ship as a baseline.

* `Text.Sentiment.Backends.Lexicon` automatically resolves per-language negators from `Text.Sentiment.Lexicons.AFINN.negators/1` based on the requested `:language` option, so non-English text gets negation handling out of the box. Callers can still override with an explicit `:negators` list.

* `mix text.gen_afinn_lexicons` regenerates `priv/sentiment/` from the vendored `data/affin/` source files. Hand-curated TSVs are preserved unless `--overwrite` is passed.

### Changed

* The `:unicode_string` dependency requirement is `~> 2.1`. The 2.1 release replaces its regex evaluator with a single-pass DFA engine; benchmarks show ~17× faster word-cloud builds for typical English prose, with linear (rather than O(N²)) scaling on long unbroken inputs.

* `Text.Word.word_count/2` documentation now explicitly calls out that the default `&String.split/1` splitter does not implement UAX #29 segmentation and does not work for languages without inter-word whitespace (Chinese, Japanese, Korean, Thai, Lao, Khmer, Burmese). Examples show how to pass a UAX-aware or dictionary-aware splitter for those cases.

## [0.3.0] — 2026-04-29

### Added

* `Text.WordCloud` — multilingual keyword extraction returning a weighted term list suitable for rendering as a word cloud. Six backends: YAKE! (default, unsupervised statistical), frequency, RAKE, TextRank, TF-IDF (requires `:reference_corpus`), and KeyBERT (neural, requires `:bumblebee`). The `:stem` option (requires the optional `:text_stemmer` dependency) buckets morphological variants — `demolish`, `demolished`, `demolishing` — into a single entry labelled with the most-frequent surface form.

* `Text.WordCloud.Layout` — Wordle-style Archimedean-spiral packing that produces renderer-agnostic `(x, y, width, height, font_size, rotation)` placements. Pluggable `:font_metrics` callback so callers can supply pixel-accurate metrics from their actual font stack.

* `Text.WordCloud.SVG` — renders placements as a self-contained SVG document. Pluggable `:palette` (list of hex strings, a `Color.Palette.Tonal` scale, a `Color.Palette.Theme`, or `nil` for single-colour) plus three mapping strategies (`:by_weight`, `:by_index`, `:by_hash`). Hex-string palettes work without optional deps; `Color.Palette` structs require the optional `:color` dependency.

* `Text.Stopwords` — bundled multilingual stopword lists from [stopwords-iso](https://github.com/stopwords-iso/stopwords-iso) (~60 languages, MIT license). Public API: `for/1`, `contains?/2`, `available_languages/0`, `available?/1`, `union/2`, `extend/2`. Generation tooling lives in `mix text.gen_stopwords`.

* `mix text.download_models --keybert` — pre-fetches the multilingual MiniLM sentence-transformer used by `Text.WordCloud.Backends.KeyBERT` (~470 MB). The `--bumblebee` shorthand now includes `--keybert` alongside `--sentiment --pos --ner`.

* `Text.POS` — part-of-speech tagging via the optional `:bumblebee` dependency. English by default (`vblagoje/bert-english-uncased-finetuned-pos`); override `:model` for other checkpoints. Returns coarse-grained tag atoms (`:noun`, `:verb`, `:adj`, …) with confidence scores.

* `Text.NER` — named-entity recognition via the optional `:bumblebee` dependency. Multilingual by default (`Davlan/bert-base-multilingual-cased-ner-hrl`, 10 high-resource languages, CoNLL-2003 tag set). Returns `Text.NER.Entity` structs with span byte offsets, type atom (`:per`, `:org`, `:loc`, `:misc`), and score.

* `Text.Embedding` — load pre-trained word vectors in fastText `.vec` format. Exposes `vector/2`, `similarity/3`, `nearest/3`, and `analogy/5` over an L2-normalised `Nx` matrix. Supports `:filter` and `:max_tokens` options for partial loads.

* `Text.Language.Classifier.Fasttext.ScriptDetector.han_variant/1` — disambiguates Simplified (`:Hans`) from Traditional (`:Hant`) Chinese using a curated codepoint-frequency analysis. `detect/1` now returns `:Hans` or `:Hant` directly for Han text when the input is unambiguous, falling back to `:Hani` otherwise. The script signal flows through to `Text.Language.Classifier.Fasttext.Locale.resolve/2`, producing `zh-Hans-CN` vs `zh-Hant-TW` automatically.

* `Text.Language.normalize/1` and `Text.Language.to_locale_string/1` — every public function in the package that takes a `:language` or `:locale` option now accepts an atom, a string (BCP-47 or otherwise), or a `Localize.LanguageTag` struct (when the optional `:localize` dependency is loaded). The new helpers normalise to the language subtag (atom) or to a canonical BCP-47 string respectively.

* `Text.Sentiment.Backend` behaviour with two shipped backends: `Text.Sentiment.Backends.Lexicon` (the default — lexicon-based, multilingual via AFINN, always available) and `Text.Sentiment.Backends.Bumblebee` (optional — neural via [Bumblebee](https://hex.pm/packages/bumblebee) and XLM-RoBERTa, requires `:bumblebee` and `:exla` deps). Routing via the `:backend` option to `Text.Sentiment.analyze/2` or globally via the `:sentiment_backend` application configuration.

* `Text.Sentiment` — multilingual lexicon-based sentiment analysis. Returns a label (`:positive`, `:negative`, `:neutral`), a normalised compound score, and the matched-token count. Handles negation (`"not good"` flips polarity) and intensifiers (`"very good"` boosts) via VADER-style scalars.

* `Text.Sentiment.Lexicons.AFINN` — bundled [AFINN](https://github.com/fnielsen/afinn) sentiment lexicons (Apache 2.0) for English, Danish, Finnish, French, Polish, Swedish, and Turkish, plus a language-agnostic emoticon lexicon. Routed automatically by `Text.Sentiment.analyze/2`'s `:language` option.

* `Text.Sentiment.lexicon_for/2` — composes a per-language lexicon with the emoticon lexicon and/or domain-specific overrides.

* `Text.Language.Classifier.Fasttext` — a pure-Elixir port of fastText's `lid.176` language identification model. Validated bit-for-bit against the official C++/Python reference for hashing, subword extraction, feature assembly, and tree traversal. See the README for usage.

* `Text.Language.Classifier.Fasttext.ModelLoader.load/2` parses an `lid.176.bin` file (~126 MB) into a typed `Model` struct with the input/output matrices held as `Nx` tensors.

* `Text.Language.Classifier.Fasttext.detect/3`, `classify/2`, and `to_locale/2` for the public detection API.

* `Text.Language.Classifier.Fasttext.ScriptDetector` for Unicode-script-of-text classification, used to disambiguate multi-script locales (e.g. `sr-Latn` vs `sr-Cyrl`). Backed by the [`unicode`](https://hex.pm/packages/unicode) Hex package.

* `Text.Language.Classifier.Fasttext.Locale.resolve/2` for CLDR-canonical locale assembly via likely-subtags. Uses the optional [`localize`](https://hex.pm/packages/localize) dependency when present, with a built-in fallback table for the most common languages otherwise.

* `mix text.download_lid176` task that fetches `lid.176.bin` into `priv/lid_176/`. The model file is gitignored and not part of the Hex package.

* `mix text.download_models` task (plural) that pre-fetches every external model used by `:text` — `lid.176.bin` plus the default Hugging Face checkpoints behind `Text.Sentiment.Backends.Bumblebee`, `Text.POS`, and `Text.NER` — for production environments that need every artefact present at boot. Selection flags (`--lid176`, `--sentiment`, `--pos`, `--ner`, `--bumblebee`) limit the download to a subset.

* `mix text.gen_subword_fixtures`, `mix text.gen_features_fixtures`, `mix text.gen_predict_fixtures` (via `priv/scripts/*.py`) for regenerating the differential test fixtures against the reference `fasttext` Python bindings.

* `docs/lid176_binary_format.md` — full byte-layout specification of fastText's model file, derived from the C++ source.

### Changed

* The minimum Elixir version is now `~> 1.17` (raised from `~> 1.8`). All development and testing targets Elixir 1.20 on Erlang/OTP 28.

* Added required dependencies on `:nx` and `:unicode`. Optional dependencies on `:exla` (recommended for inference performance) and `:localize` (for CLDR-canonical locale resolution).

* The fastText inference forward pass (`take + mean + dot`, plus the softmax tail for softmax-loss models) is now wrapped in `Nx.Defn` so that an EXLA-compiled execution runs the entire pass as a single fused XLA kernel. With EXLA configured as both backend and `defn` compiler, per-prediction wall time on `lid.176` drops from roughly 200 μs to ~100 μs — about 2× over the unfused EXLA path and 6-9× over `Nx.BinaryBackend`. Bit-equivalent to the pre-fusion form; the test suite passes both ways.

* The hierarchical-softmax scoring path is now also fused into the same `defn` graph: per-leaf paths through the Huffman tree are pre-computed at model load time and stored as fixed-shape tensors on `Text.Language.Classifier.Fasttext.HuffmanTree`. The recursive BEAM-side DFS (and its accompanying f32-rounding workaround) is gone. For `lid.176` specifically the latency is comparable to the previous DFS approach (~125 μs vs ~110 μs) — the win materialises for larger label spaces. The simpler architecture removes a fragile spot.

* Hex package version bumped to `0.3.0`.

### Removed

* **Breaking:** the legacy n-gram language classifiers (`Text.Language.Classifier.NaiveBayesian`, `CummulativeFrequency`, `RankOrder`) and their supporting modules (`Text.Language`, `Text.Language.Classifier`, `Text.Corpus`, `Text.Vocabulary`). These required a separately-installed corpus (`text_corpus_udhr`) and were not competitive with the fastText classifier on inputs outside the UDHR register. Use `Text.Language.Classifier.Fasttext.classify/2` and `detect/3` instead.

* The `:meeseeks` build-time HTML scraper dependency along with the English-inflection scraper module (`Text.Inflect.Data.En`) and its `mix text.create_english_plurals` task. Pluralization data continues to ship as a precompiled ETF blob in `priv/inflection/en/en.etf`; only the regeneration tooling is gone.

* `Text.Ngram.Frequency` struct, `Text.frequency_tuple` typedef, and the `Text.ensure_compiled?/1` helper. All three existed solely to support the deleted classifier behaviour and had no other callers.

## [0.2.0] — 2020-06-28

### Added

* Pluralization for English words.

* Language detection classifiers — corpora defined in separate libraries, e.g. [text_corpus_udhr](https://hex.pm/packages/text_corpus_udhr).

### Changed

* Refactored word counting.

## [0.1.0] — 2019-08-26

### Added

* Initial version implementing `ngram`s.

