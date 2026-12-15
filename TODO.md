# TODO

Work planned for `text`, toward closing the gap with the Python (NLTK / spaCy / TextBlob / gensim / textstat) and Ruby (treat / pragmatic_segmenter / ruby-spacy) general-purpose NLP toolkits. What shipped in each release is in `CHANGELOG.md`.

## Open

* [ ] **`:strict_idn` takes UTS #39 options, and covers email hosts** — accept a keyword list (`strict_idn: [allowed_confusable_scripts: [:cyrillic]]`) as well as `true`, passed to `Text.Extract.Script.safe_host?/2`, so a host such as `рус.рф` can be allowed on purpose. Apply the same label check to email hosts, which today get only the STD3 rules: `bob@xn--80ak6aa92e.com` is accepted while the same host in a URL is refused.

* [ ] **House-style sweep of `lib`** — rewrite the 531 keyword-form clauses (`def f(x), do: …`) in full block form and break the 54 one-line multi-step pipelines onto separate lines. A separate commit with no change in behaviour.

* [ ] **`unicode_emoji` package** — extract a standalone hex package, like `unicode_string` and `unicode_set`, with the full CLDR emoji annotations: short names, keywords, presentation and component flags, ZWJ sequences and skin-tone modifiers. `Text.Emoji` then drops its hand-curated lookup and handles ZWJ sequences such as `👨‍👩‍👧‍👦` as one emoji rather than four.

* [ ] **`Text.Summarize` similarity backends** — offer TF-IDF cosine as well as Jaccard, and static-embedding cosine when `Text.Embedding` is loaded.

* [ ] **Lemma data as separate hex packages** — per-language `:text_lemma_<lang>` companion packages, so apps depend only on the languages they need. This is the long-term answer to the package size limit that keeps non-English dictionaries out of `text`.

## In progress

* [ ] **Bad-input audit of the public modules** — every public function returns a value rather than raising on `nil`, invalid UTF-8, wrong types or bad options. Done for `Text.Extract`, `Text.Language` and the fastText dictionary decoder; the other modules are next.

## Deferred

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

* [x] **`mix text.download_lemma_data`** — fetches non-English lemma dictionaries into the `Text.Data` cache, since bundling them would push the package near hex's 8 MB limit. 2026-05-02, v0.5.0.

* [x] **Bundled-data extensions** — Dale-Chall and Spache word lists, hyphenation and word-frequency packs for `de`, `fr`, `es`, `it`, `nl` and `pt`, and the Emoji Sentiment Ranking. 2026-05-02, v0.5.0.

* [x] **Pure-BEAM modules** — `Text.Syllable`, `Readability`, `Hyphenation`, `WordFreq`, `Spell`, `Lemma`, `Truecase`, `Clean`, `Emoji`, `PII` and `Summarize`. 2026-05-01, v0.4.0.
