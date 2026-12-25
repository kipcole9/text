# TODO

Work planned for `text`, toward closing the gap with the Python (NLTK / spaCy / TextBlob / gensim / textstat) and Ruby (treat / pragmatic_segmenter / ruby-spacy) general-purpose NLP toolkits. What shipped in each release is in `CHANGELOG.md`.

## Open

* [ ] **Hyphenation packs that include another file or use macros** — Norwegian Bokmål and Nynorsk (`nb`, `nn`) load with no patterns because their files only `\input` `hyph-no.tex`, and Esperanto (`eo`) loses the patterns written as TeX macros.

* [ ] **Hyphenation minima from the wrong header** — a pack's left and right minima are read from the `generation` section of its header rather than `typesetting`. It affects `af`, `cs`, `sa`, `sh-latn`, `sq` and `sv`, none of them bundled.

* [ ] **`Text.Wrap`** — wrap plain text to a width, choosing breaks for the whole paragraph, with optional hyphenation. Needs a display-width function in `unicode_string`. Design in [plans/wrap.md](plans/wrap.md).

* [ ] **`unicode_emoji` package** — extract a standalone hex package, like `unicode_string` and `unicode_set`, with the full CLDR emoji annotations: short names, keywords, presentation and component flags, ZWJ sequences and skin-tone modifiers. `Text.Emoji` then drops its hand-curated lookup and handles ZWJ sequences such as `👨‍👩‍👧‍👦` as one emoji rather than four.

* [ ] **`Text.Summarize` similarity backends** — offer TF-IDF cosine as well as Jaccard, and static-embedding cosine when `Text.Embedding` is loaded.

* [ ] **Lemma data as separate hex packages** — per-language `:text_lemma_<lang>` companion packages, so apps depend only on the languages they need. This is the long-term answer to the package size limit that keeps non-English dictionaries out of `text`.

## Blocked

* [ ] **Remove the clang CI workaround** — `CXX: clang++` and `CFLAGS: -Wno-invalid-specialization` in `ci.yml` let `exla` 1.1.0 build on Linux, where no GCC accepts its XLA headers. Blocked on an `exla` release that allows `xla` 0.12 (merged on Nx `main` in 3be9b10); then update the lock and drop both lines from `ci.yml`.

## Deferred

* [ ] **Quantized fastText models** — read `lid.176.ftz` (917 KB) as well as the full `lid.176.bin`. Deferred until the size of the full model is a problem for someone.

* [ ] **Batched language identification** — run `Text.Language.Classifier.Fasttext` behind an `Nx.Serving` for high-volume use. Deferred until there is demand.

* [ ] **CLDR-tailored segmentation** — locale-specific word and sentence rules. Deferred until the `unicode_set` regex engine supports them.

### Optional ML extensions (Bumblebee)

These follow the pattern of `Text.Sentiment`, `Text.POS` and `Text.NER`: pure code, with the model behind the optional `:bumblebee` dependency. Deferred until there is demand for each.

* [ ] **`Text.Embedding.Sentence`** — sentence-transformers checkpoints via Bumblebee, the contextual counterpart to the static fastText `Text.Embedding`.

* [ ] **`Text.Classify.ZeroShot`** — zero-shot classification with BART-MNLI or DeBERTa-MNLI.

* [ ] **`Text.Translate`** — translation with NLLB-200 or MarianMT.

* [ ] **`Text.QA`** — span-extraction question answering with a BERT-style model.

* [ ] **`Text.Toxicity` and `Text.Emotion`** — fine-tuned classifier wrappers with the same shape as the neural backend of `Text.Sentiment`.

* [ ] **`Text.Summarize.abstractive/2`** — abstractive summarisation with a Bumblebee seq2seq model (BART, T5, Pegasus).

### Heavy or stretch

Each of these would dominate the project; revisit only if there is clear demand.

* [ ] **Dependency parsing** — spaCy and Stanza territory.

* [ ] **Coreference resolution** — needs a trained model and a span representation `text` does not have yet.

* [ ] **Constituency parsing** — as for dependency parsing.

* [ ] **Topic modelling** — LDA and NMF are largely superseded by embeddings plus clustering for most uses.

* [ ] **Text augmentation** — `nlpaug`-style; low demand.

## Done

* [x] **`Text.Hyphenation` on combining marks** — the same break points in every normalization form, counted in graphemes, checked against LuaTeX for all 81 pattern files. 2026-12-26.

* [x] **1.1.0 release review** — word lists, licences, bad-input handling, README, guides, function docs and dependencies. 2026-12-26, v1.1.0.

* [x] **House-style sweep** — every `def` and `if` in block form, one `|>` per line (doctests included), `is_nil/1` and list shapes instead of `== nil` and `== []`, value attributes at the top of each module, and two-branch `case`s on `nil` or one constant written as `if`. 2026-12-17, unreleased (1.1.0).

* [x] **Stop writing `:persistent_term` at runtime** — language tables, runtime entries and Bumblebee servings live in the supervised `Text.Cache`, one row per entry, with misses remembered for a minute. 2026-12-16, unreleased (1.1.0).

* [x] **Bad-input audit of the public modules** — every documented public function returns its empty value or `{:error, reason}` for `nil`, invalid UTF-8, wrong types and bad options, in nine batches. 2026-12-15, unreleased (1.1.0).

* [x] **`:strict_idn` takes UTS #39 options and covers email hosts** — a keyword list of `safe_host?/2` options, and the label check on email hosts. 2026-12-15, unreleased (1.1.0).

* [x] **`mix text.download_lemma_data`** — fetches non-English lemma dictionaries into the `Text.Data` cache, since bundling them would push the package near hex's 8 MB limit. 2026-05-02, v0.5.0.

* [x] **Bundled-data extensions** — Dale-Chall and Spache word lists, hyphenation and word-frequency packs for `de`, `fr`, `es`, `it`, `nl` and `pt`, and the Emoji Sentiment Ranking. 2026-05-02, v0.5.0.

* [x] **Pure-BEAM modules** — `Text.Syllable`, `Readability`, `Hyphenation`, `WordFreq`, `Spell`, `Lemma`, `Truecase`, `Clean`, `Emoji`, `PII` and `Summarize`. 2026-05-01, v0.4.0.
