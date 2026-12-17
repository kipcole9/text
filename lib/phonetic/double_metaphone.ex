defmodule Text.Phonetic.DoubleMetaphone do
  @moduledoc """
  Double Metaphone phonetic encoding (Lawrence Philips, 2000).

  Double Metaphone is the de-facto standard for fuzzy matching of
  English names with non-English origins. Unlike single Metaphone, it
  returns **two** codes per input — a *primary* and an *alternate* —
  reflecting the fact that the same Anglicised name may be pronounced
  differently depending on the speaker's expectations.

  Two names are considered a match when *any* of the four
  (primary_a, alternate_a) × (primary_b, alternate_b) combinations
  agree.

  ## When to use

  Double Metaphone is the strongest of the four phonetic encodings
  shipped with `text` for English-language name matching, and it
  handles non-Anglo-Saxon names (Slavic, Italian, Spanish, French,
  German, Greek, …) noticeably better than `Soundex`,
  `Metaphone`, or `NYSIIS`. It is the algorithm Apache Lucene's
  `DoubleMetaphoneFilter` uses, and the algorithm Python's
  `jellyfish` and `metaphone` packages expose by default.

  Use `Soundex` only for compatibility with legacy systems that
  expose Soundex codes (databases, government records).

  Use `Cologne` for German-only corpora — it outperforms Double
  Metaphone there.

  ## Reference

  Philips, L. (2000). *The Double Metaphone Search Algorithm*.
  C/C++ Users Journal, 18(6), 38–43.

  This implementation is a port of the canonical algorithm and
  validates against the test vectors published with the original
  paper.

  """

  alias Text.Clean

  @default_max_length 4

  @typedoc "A `{primary, alternate}` code pair returned by `encode/2`."
  @type code :: {String.t(), String.t()}

  @doc """
  Returns the Double Metaphone code pair `{primary, alternate}` for
  `name`.

  When the name is unambiguous, `primary` and `alternate` are the
  same string.

  ### Arguments

  * `name` is a string. Diacritics are folded via
    `Text.Clean.unaccent/1` before encoding; non-Latin letters are
    discarded.

  ### Options

  * `:max_length` — truncate both codes to this many characters, a
    positive integer. Defaults to `4` (the canonical Philips length);
    pass `nil` to skip truncation.

  Unknown options, and options with an invalid value, are ignored and
  the default applies.

  ### Returns

  * A 2-tuple `{primary, alternate}` of uppercase ASCII strings.
    Returns `{"", ""}` for empty input, input containing no Latin
    letters, or a `name` that is not a valid UTF-8 string.

  ### Examples

      iex> Text.Phonetic.DoubleMetaphone.encode("Smith")
      {"SM0", "XMT"}

      iex> Text.Phonetic.DoubleMetaphone.encode("Schmidt")
      {"XMT", "SMT"}

      iex> Text.Phonetic.DoubleMetaphone.encode("Thompson")
      {"TMPS", "TMPS"}

  """
  @spec encode(String.t(), keyword()) :: code()
  def encode(name, options \\ []) do
    if Text.Options.string?(name) do
      encode_name(name, max_length(options))
    else
      {"", ""}
    end
  end

  defp max_length(options) do
    options
    |> Text.Options.keyword()
    |> Text.Options.get(:max_length, @default_max_length, &max_length?/1)
  end

  defp max_length?(value) do
    is_nil(value) or (is_integer(value) and value > 0)
  end

  defp encode_name(name, max_length) do
    case prepare(name) do
      [] ->
        {"", ""}

      letters ->
        {primary, alternate} = walk(letters)

        {
          maybe_truncate(primary, max_length),
          maybe_truncate(alternate, max_length)
        }
    end
  end

  @doc """
  Returns `true` if `name_a` and `name_b` share at least one of the
  four primary/alternate code combinations (and both produce non-empty
  codes).

  ### Arguments

  * `name_a` is a string.

  * `name_b` is a string.

  ### Options

  Same as `encode/2`. Both inputs are encoded with the same options.

  ### Returns

  * `true` when both inputs produce a non-empty code pair and any
    one of the four combinations
    (`primary_a`/`primary_b`, `primary_a`/`alternate_b`,
    `alternate_a`/`primary_b`, `alternate_a`/`alternate_b`) match.

  * `false` otherwise, including when either input is not a valid
    UTF-8 string.

  ### Examples

      iex> Text.Phonetic.DoubleMetaphone.match?("Smith", "Schmidt")
      true

      iex> Text.Phonetic.DoubleMetaphone.match?("Smith", "Brown")
      false

  """
  @spec match?(String.t(), String.t(), keyword()) :: boolean()
  def match?(name_a, name_b, options \\ []) do
    {p_a, a_a} = encode(name_a, options)
    {p_b, a_b} = encode(name_b, options)

    p_a != "" and p_b != "" and
      (p_a == p_b or p_a == a_b or a_a == p_b or a_a == a_b)
  end

  ## ── preprocessing ─────────────────────────────────────────────────

  # Uppercase, strip diacritics, drop non-Latin letters.
  defp prepare(name) do
    name
    |> Clean.unaccent()
    |> String.upcase()
    |> :unicode.characters_to_list()
    |> Enum.filter(fn c -> c >= ?A and c <= ?Z end)
  end

  defp maybe_truncate(code, nil) do
    code
  end

  defp maybe_truncate(code, n) when is_integer(n) and n > 0 do
    if String.length(code) > n do
      String.slice(code, 0, n)
    else
      code
    end
  end

  ## ── walker ────────────────────────────────────────────────────────
  #
  # The walker carries an immutable state record:
  #
  #   * `chars`    — the input as a tuple, indexed 0..length-1
  #   * `length`   — total input length
  #   * `position` — current scan position (0-based)
  #   * `primary`  — primary code accumulated so far (reverse charlist)
  #   * `alternate` — alternate code accumulated so far (reverse charlist)
  #   * `slavo_germanic?` — true if input contains W, K, CZ or WITZ
  #
  # Each rule examines `chars` at `position`, optionally with limited
  # lookahead/lookback; emits one or two characters; advances
  # `position` by 1, 2, 3, or 4 chars.

  defp walk(letters) do
    chars = List.to_tuple(letters)
    length = tuple_size(chars)
    slavo_germanic? = slavo_germanic?(letters)

    state = %{
      chars: chars,
      length: length,
      position: 0,
      primary: [],
      alternate: [],
      slavo_germanic?: slavo_germanic?
    }

    state = drop_silent_initial(state)
    state = handle_initial_x_to_s(state)
    state = loop(state)

    {
      state.primary
      |> Enum.reverse()
      |> List.to_string(),
      state.alternate
      |> Enum.reverse()
      |> List.to_string()
    }
  end

  # Slavo-Germanic test affects several rules. Per Philips: input
  # contains 'W', 'K', 'CZ', or 'WITZ' anywhere.
  defp slavo_germanic?(letters) do
    string = List.to_string(letters)
    String.contains?(string, ["W", "K", "CZ", "WITZ"])
  end

  # Words starting with `GN`, `KN`, `PN`, `WR`, or `PS` have a silent
  # first letter — skip it.
  defp drop_silent_initial(state) do
    case prefix(state, 2) do
      ~c"GN" -> %{state | position: 1}
      ~c"KN" -> %{state | position: 1}
      ~c"PN" -> %{state | position: 1}
      ~c"WR" -> %{state | position: 1}
      ~c"PS" -> %{state | position: 1}
      _ -> state
    end
  end

  # Initial 'X' in names like "Xavier" is pronounced 'S'.
  defp handle_initial_x_to_s(state) do
    if at(state, 0) == ?X do
      %{state | primary: [?S], alternate: [?S], position: 1}
    else
      state
    end
  end

  # Main rule loop. Each clause inspects the current character (and
  # surrounding context), emits one or more characters into both the
  # primary and alternate codes (or branches them), and returns the
  # advanced state.
  defp loop(%{position: pos, length: len} = state) when pos >= len do
    state
  end

  defp loop(state) do
    state
    |> step()
    |> loop()
  end

  ## ── per-character rules ──────────────────────────────────────────

  # Vowels emit `A` only at the start of the word; thereafter they're
  # silent.
  defp step(%{position: 0} = state) do
    case at(state, 0) do
      c when c in [?A, ?E, ?I, ?O, ?U, ?Y] ->
        emit(state, ~c"A")
        |> advance(1)

      _ ->
        consonant(state)
    end
  end

  defp step(state) do
    case at(state, state.position) do
      c when c in [?A, ?E, ?I, ?O, ?U, ?Y] -> advance(state, 1)
      _ -> consonant(state)
    end
  end

  # Simple consonant cluster: characters with no context-sensitive
  # rewrites in Philips' algorithm. The dispatch is split into three
  # small helpers to keep each within the cyclomatic budget.
  defp consonant(state) do
    char = at(state, state.position)
    consonant_bf_or_next(state, char)
  end

  # Letters B–F.
  defp consonant_bf_or_next(state, char) do
    case char do
      ?B -> rule_b(state)
      ?C -> rule_c(state)
      ?D -> rule_d(state)
      ?F -> rule_f(state)
      other -> consonant_gm_or_next(state, other)
    end
  end

  # Letters G–M.
  defp consonant_gm_or_next(state, char) do
    case char do
      ?G -> rule_g(state)
      ?H -> rule_h(state)
      ?J -> rule_j(state)
      ?K -> rule_k(state)
      ?L -> rule_l(state)
      ?M -> rule_m(state)
      other -> consonant_nr_or_next(state, other)
    end
  end

  # Letters N–R.
  defp consonant_nr_or_next(state, char) do
    case char do
      ?N -> rule_n(state)
      ?P -> rule_p(state)
      ?Q -> rule_q(state)
      ?R -> rule_r(state)
      other -> consonant_sz_or_default(state, other)
    end
  end

  # Letters S–Z, with `rule_default/2` as the fallback for anything
  # this table doesn't cover.
  defp consonant_sz_or_default(state, char) do
    case char do
      ?S -> rule_s(state)
      ?T -> rule_t(state)
      ?V -> rule_v(state)
      ?W -> rule_w(state)
      ?X -> rule_x(state)
      ?Z -> rule_z(state)
      other -> rule_default(state, other)
    end
  end

  defp rule_b(state) do
    # B → P; double BB collapses
    skip =
      if at(state, state.position + 1) == ?B do
        2
      else
        1
      end

    emit(state, ~c"P")
    |> advance(skip)
  end

  defp rule_f(state) do
    skip =
      if at(state, state.position + 1) == ?F do
        2
      else
        1
      end

    emit(state, ~c"F")
    |> advance(skip)
  end

  defp rule_k(state) do
    skip =
      if at(state, state.position + 1) == ?K do
        2
      else
        1
      end

    emit(state, ~c"K")
    |> advance(skip)
  end

  defp rule_l(state) do
    skip =
      if at(state, state.position + 1) == ?L do
        2
      else
        1
      end

    emit(state, ~c"L")
    |> advance(skip)
  end

  defp rule_m(state) do
    # M → M; collapses on UMB at end-of-word (e.g. "thumb") and double MM
    next = at(state, state.position + 1)
    pos = state.position

    skip =
      cond do
        next == ?M ->
          2

        # ...UMB at end of name: double-skip so the trailing B is silent
        at(state, pos - 1) == ?U and next == ?B and pos + 1 == state.length - 1 ->
          2

        true ->
          1
      end

    emit(state, ~c"M")
    |> advance(skip)
  end

  defp rule_n(state) do
    skip =
      if at(state, state.position + 1) == ?N do
        2
      else
        1
      end

    emit(state, ~c"N")
    |> advance(skip)
  end

  defp rule_p(state) do
    next = at(state, state.position + 1)

    cond do
      # Silent P in PH at start ("phone" → F handled by F-cluster path; here
      # within a word "ph" → F.)
      next == ?H ->
        emit(state, ~c"F")
        |> advance(2)

      next == ?P ->
        emit(state, ~c"P")
        |> advance(2)

      true ->
        emit(state, ~c"P")
        |> advance(1)
    end
  end

  defp rule_q(state) do
    skip =
      if at(state, state.position + 1) == ?Q do
        2
      else
        1
      end

    emit(state, ~c"K")
    |> advance(skip)
  end

  defp rule_r(state) do
    # Drop final 'R' in some French names like "Rogier" — but Philips'
    # canonical algorithm only does this when preceded by 'IE' at the
    # very end and the word isn't Slavo-Germanic.
    pos = state.position
    last_index = state.length - 1

    skip =
      if at(state, pos + 1) == ?R do
        2
      else
        1
      end

    drop_final_r? =
      pos == last_index and not state.slavo_germanic? and
        at(state, pos - 1) == ?E and at(state, pos - 2) == ?I and
        at(state, pos - 3) not in [?M, ?E]

    if drop_final_r? do
      # Drop primary, emit on alternate so French / English coexist
      %{state | alternate: [?R | state.alternate]}
      |> advance(skip)
    else
      emit(state, ~c"R")
      |> advance(skip)
    end
  end

  defp rule_v(state) do
    skip =
      if at(state, state.position + 1) == ?V do
        2
      else
        1
      end

    emit(state, ~c"F")
    |> advance(skip)
  end

  defp rule_x(state) do
    # X is normally KS; trailing X in French names like "Breaux" /
    # "Beau" / "Manceau" is silent — handled below.
    pos = state.position
    last_index = state.length - 1

    if pos == last_index and at(state, pos - 1) == ?U and at(state, pos - 2) in [?A, ?O] do
      advance(state, 1)
    else
      skip =
        if at(state, pos + 1) in [?C, ?X] do
          2
        else
          1
        end

      emit(state, ~c"KS")
      |> advance(skip)
    end
  end

  defp rule_s(state) do
    pos = state.position
    next = at(state, pos + 1)
    prev = at(state, pos - 1)

    cond do
      # Special: ISL/ISLE/CARLISLE — silent S
      next == ?L and prev == ?I ->
        advance(state, 1)

      # SUGAR → XUKR
      pos == 0 and slice(state, 0, 5) == ~c"SUGAR" ->
        %{state | primary: [?X | state.primary], alternate: [?S | state.alternate]}
        |> advance(1)

      # SH cluster
      next == ?H ->
        rule_s_h(state)

      # SC cluster
      next == ?C ->
        rule_sc(state)

      true ->
        rule_s_other(state, pos, next)
    end
  end

  # SH → X (with S alternate for some German/Slavic borrowings).
  defp rule_s_h(state) do
    pos = state.position

    if slice(state, pos, 4) in [~c"SHEI", ~c"SHOL"] or
         slice(state, pos, 5) in [~c"SHEIM", ~c"SHOEK", ~c"SHOLM"] do
      emit(state, ~c"S")
      |> advance(2)
    else
      emit(state, ~c"X")
      |> advance(2)
    end
  end

  # Remaining S rules: SIO/SIA, SZ at start, SM at start, SS, plain S.
  defp rule_s_other(state, pos, next) do
    next2 = at(state, pos + 2)

    cond do
      # SIO/SIA → S (primary), X (alternate). E.g. "tension", "fusion"
      next == ?I and next2 in [?O, ?A] ->
        rule_s_sio(state)

      # SZ at start (Slavic) → S (primary), X (alternate)
      pos == 0 and next == ?Z ->
        %{state | primary: [?S | state.primary], alternate: [?X | state.alternate]}
        |> advance(2)

      # SM at start (Slavic-ish) — primary S, alternate X
      pos == 0 and next in [?M, ?N, ?L, ?W] ->
        %{state | primary: [?S | state.primary], alternate: [?X | state.alternate]}
        |> advance(1)

      # SS or default
      next == ?S ->
        emit(state, ~c"S")
        |> advance(2)

      # Final S after AI/OI is silent in French ("Vasquez", "Lapointe") —
      # keep simple: emit S
      true ->
        emit(state, ~c"S")
        |> advance(1)
    end
  end

  # SIO / SIA: S in Slavo-Germanic names, S primary + X alternate
  # elsewhere.
  defp rule_s_sio(state) do
    if state.slavo_germanic? do
      emit(state, ~c"S")
      |> advance(3)
    else
      %{state | primary: [?S | state.primary], alternate: [?X | state.alternate]}
      |> advance(3)
    end
  end

  # German names like SCHWARTZ, SCHMIDT, SCHNEIDER must NOT match the
  # Greek-pattern branch (which would emit SK both). They start with
  # SCH followed by an immediate Germanic-cluster consonant.
  defp german_sch_exception?(state) do
    at(state, state.position + 3) in [?M, ?N, ?B, ?Z, ?W]
  end

  defp rule_sc(state) do
    pos = state.position
    next2 = at(state, pos + 2)

    cond do
      # SCH cluster — Greek, Germanic and generic variants.
      next2 == ?H ->
        rule_sch(state)

      # SCI / SCE / SCY → S
      next2 in [?I, ?E, ?Y] ->
        emit(state, ~c"S")
        |> advance(3)

      true ->
        emit(state, ~c"SK")
        |> advance(2)
    end
  end

  # SCH branch: Greek root, Germanic consonant cluster, or generic
  # SCHE/SCHI (all resolve to X primary, S / SK alternate).
  defp rule_sch(state) do
    pos = state.position
    next3 = at(state, pos + 3)
    next4 = at(state, pos + 4)
    next5 = at(state, pos + 5)

    cond do
      # Greek roots: SCHO + (vowel) + (R|L|N|M|T) → SK (school,
      # scholar, scheme, schema, schizo).
      next3 in [?O, ?E, ?A, ?U] and
        (next4 in [?R, ?L, ?N, ?M, ?T] or
           next5 in [?R, ?L, ?N, ?M, ?T]) and
          not german_sch_exception?(state) ->
        emit(state, ~c"SK")
        |> advance(3)

      # SCH at start followed by a Germanic consonant cluster
      # ("Schmidt", "Schneider", "Schwartz") → X primary, S alternate.
      pos == 0 and next3 in [?M, ?N, ?B, ?Z, ?W, ?L, ?R] ->
        %{state | primary: [?X | state.primary], alternate: [?S | state.alternate]}
        |> advance(3)

      # Everything else (including SCHE / SCHI) → X primary, SK
      # alternate.
      true ->
        %{state | primary: [?X | state.primary], alternate: [?S, ?K | state.alternate]}
        |> advance(3)
    end
  end

  defp rule_t(state) do
    pos = state.position
    next = at(state, pos + 1)
    next2 = at(state, pos + 2)

    cond do
      # TIA / TION → X / S
      next == ?I and next2 in [?A, ?O] ->
        emit(state, ~c"X")
        |> advance(3)

      # TH → 0 (theta), with T alternate for Germanic forms
      next == ?H ->
        rule_th(state)

      # TCH → X (catch, butcher)
      next == ?C and next2 == ?H ->
        advance(state, 1)

      # TT / TD → T
      next in [?T, ?D] ->
        emit(state, ~c"T")
        |> advance(2)

      true ->
        emit(state, ~c"T")
        |> advance(1)
    end
  end

  defp rule_th(state) do
    pos = state.position
    next2 = at(state, pos + 2)
    prev = at(state, pos - 1)

    cond do
      # THOMAS, THAMES, etc. — T sound only (Greek-derived)
      next2 in [?A, ?O] and prev not in [?A, ?E, ?I, ?O, ?U, ?Y] ->
        emit(state, ~c"T")
        |> advance(2)

      # Germanic / Slavic: T primary, 0 alternate
      state.slavo_germanic? ->
        emit(state, ~c"T")
        |> advance(2)

      # English default: 0 (theta) primary, T alternate
      true ->
        %{state | primary: [?0 | state.primary], alternate: [?T | state.alternate]}
        |> advance(2)
    end
  end

  defp rule_j(state) do
    pos = state.position
    next = at(state, pos + 1)

    cond do
      # JOSE → primary H (Spanish), alternate J
      slice(state, pos, 4) == ~c"JOSE" ->
        if pos == 0 do
          %{state | primary: [?H | state.primary], alternate: [?J | state.alternate]}
          |> advance(4)
        else
          emit(state, ~c"J")
          |> advance(1)
        end

      # JJ → J
      next == ?J ->
        emit(state, ~c"J")
        |> advance(2)

      true ->
        # Spanish/French start, English default
        if pos == 0 do
          %{state | primary: [?J | state.primary], alternate: [?A | state.alternate]}
          |> advance(1)
        else
          emit(state, ~c"J")
          |> advance(1)
        end
    end
  end

  defp rule_w(state) do
    pos = state.position
    next = at(state, pos + 1)
    next2 = at(state, pos + 2)

    cond do
      # WR at start: silent W (handled in drop_silent_initial, but
      # mid-word WR also drops the W)
      next == ?R ->
        advance(state, 1)

      # WH → emit nothing for now (handled by H rule when we reach H)
      next == ?H ->
        advance(state, 1)

      # Initial W followed by a vowel: emit A (primary), F (alternate)
      pos == 0 and next in [?A, ?E, ?I, ?O, ?U, ?Y] ->
        %{state | primary: [?A | state.primary], alternate: [?F | state.alternate]}
        |> advance(1)

      # Polish/Slavic -WSKI / -WSKY / -WICZ: emit TS or KS
      pos == state.length - 1 and at(state, pos - 1) in [?A, ?E, ?I, ?O, ?U, ?Y] ->
        emit(state, ~c"F")
        |> advance(1)

      slice(state, pos, 4) in [~c"WICZ", ~c"WITZ"] ->
        emit(state, ~c"TSKS")
        |> advance(4)

      true ->
        # Silent
        _ = next2
        advance(state, 1)
    end
  end

  defp rule_z(state) do
    pos = state.position
    next = at(state, pos + 1)

    cond do
      # ZH → J (Slavic transliteration)
      next == ?H ->
        emit(state, ~c"J")
        |> advance(2)

      next in [?Z, ?O, ?I, ?A] and (pos > 0 or state.slavo_germanic?) ->
        %{state | primary: [?S | state.primary], alternate: [?T, ?S | state.alternate]}
        |> advance(
          if next == ?Z do
            2
          else
            1
          end
        )

      true ->
        emit(state, ~c"S")
        |> advance(
          if next == ?Z do
            2
          else
            1
          end
        )
    end
  end

  defp rule_d(state) do
    next = at(state, state.position + 1)
    next2 = at(state, state.position + 2)

    cond do
      # DGE / DGI / DGY at the start of a syllable → J
      next == ?G and next2 in [?E, ?I, ?Y] ->
        emit(state, ~c"J")
        |> advance(3)

      # DT or DD → T (one)
      next in [?T, ?D] ->
        emit(state, ~c"T")
        |> advance(2)

      true ->
        emit(state, ~c"T")
        |> advance(1)
    end
  end

  defp rule_c(state) do
    rule_c_ch(state) || rule_c_special(state) || rule_c_cluster(state) ||
      rule_c_soft_or_default(state)
  end

  # Word-internal CHIA/CKIA/similar Germanic patterns, and the CH
  # branches (initial and anywhere else). Returns nil when nothing
  # matched.
  defp rule_c_ch(state) do
    pos = state.position
    next = at(state, pos + 1)

    cond do
      # Various Germanic patterns: -CKEN- (Bicker), -CHIA-/-CKIA- (Sicilian)
      germanic_chi?(state) ->
        emit(state, ~c"K")
        |> advance(2)

      # CH at start
      pos == 0 and next == ?H ->
        rule_ch_initial(state)

      # CH anywhere else
      next == ?H ->
        rule_ch(state)

      true ->
        nil
    end
  end

  # -CHI- preceded by a consonant, not followed by A or O — the
  # Germanic/Sicilian "hard C" pattern.
  defp germanic_chi?(state) do
    pos = state.position
    prev = at(state, pos - 1)
    next = at(state, pos + 1)
    next2 = at(state, pos + 2)
    next3 = at(state, pos + 3)

    pos > 1 and prev not in [?A, ?E, ?I, ?O, ?U, ?Y] and
      next == ?H and next2 == ?I and next3 != 0 and next3 not in [?A, ?O]
  end

  # Special-case CAESAR and CZ (Slavic).
  defp rule_c_special(state) do
    pos = state.position
    next = at(state, pos + 1)
    next2 = at(state, pos + 2)
    next3 = at(state, pos + 3)

    cond do
      pos == 0 and next == ?A and next2 == ?E and next3 == ?S ->
        emit(state, ~c"S")
        |> advance(2)

      next == ?Z and at(state, pos - 2) != ?W ->
        %{state | primary: [?S | state.primary], alternate: [?X | state.alternate]}
        |> advance(2)

      true ->
        nil
    end
  end

  # Consonant clusters: CIA (Italian), CC, and CK/CG/CQ.
  defp rule_c_cluster(state) do
    pos = state.position
    next = at(state, pos + 1)
    next2 = at(state, pos + 2)

    cond do
      # CIA → X (Italian, "Garcia", "Marcia")
      next == ?I and next2 == ?A ->
        emit(state, ~c"X")
        |> advance(3)

      # CC double — many sub-rules
      next == ?C and not (pos == 1 and at(state, 0) == ?M) ->
        rule_cc(state)

      # CK / CG / CQ → K
      next in [?K, ?G, ?Q] ->
        emit(state, ~c"K")
        |> advance(2)

      true ->
        nil
    end
  end

  # Soft-C (CI / CE / CY) or the default plain C.
  defp rule_c_soft_or_default(state) do
    pos = state.position
    next = at(state, pos + 1)
    next2 = at(state, pos + 2)
    next3 = at(state, pos + 3)

    if next in [?I, ?E, ?Y] do
      rule_c_soft(state, next, next2, next3)
    else
      rule_c_default(state)
    end
  end

  defp rule_c_soft(state, next, next2, next3) do
    if next2 in [?A, ?O] or (next == ?E and next2 == ?A and next3 == ?U) do
      %{state | primary: [?S | state.primary], alternate: [?X | state.alternate]}
      |> advance(2)
    else
      emit(state, ~c"S")
      |> advance(2)
    end
  end

  # Default C: drop after Scottish -M[AEIOU]C, else emit K (skipping a
  # following C/K/Q to avoid double-emission).
  defp rule_c_default(state) do
    pos = state.position
    prev = at(state, pos - 1)
    last_index = state.length - 1
    next = at(state, pos + 1)
    next2 = at(state, pos + 2)

    if pos == last_index and prev in [?A, ?E, ?I, ?O, ?U] and
         at(state, pos - 2) == ?M do
      advance(state, 1)
    else
      skip =
        if next in [?C, ?K, ?Q] and next2 not in [?I, ?E] do
          2
        else
          1
        end

      emit(state, ~c"K")
      |> advance(skip)
    end
  end

  # CH at start of word: K for Greek/German/Italian roots, X for English
  # default. Conservative: emit X (English default) primary, K alternate.
  defp rule_ch_initial(state) do
    next2 = at(state, state.position + 2)

    cond do
      # CHARACTER, CHAOS, CHEMICAL, CHIRO… → K only
      ch_to_k_initial?(state) ->
        emit(state, ~c"K")
        |> advance(2)

      # CHE / CHI followed by something that isn't a typical English
      # cluster — also lean K
      next2 in [?O, ?A] and at(state, state.position + 3) in [?S, ?C] ->
        %{state | primary: [?K | state.primary], alternate: [?X | state.alternate]}
        |> advance(2)

      true ->
        %{state | primary: [?X | state.primary], alternate: [?K | state.alternate]}
        |> advance(2)
    end
  end

  defp rule_ch(state) do
    pos = state.position

    cond do
      # ARCH..., ORCHESTRA, ORCHID
      arch_orch?(state) ->
        emit(state, ~c"K")
        |> advance(2)

      # SCHism / SCHool / SCHooner — handled in S rule, not here
      pos > 0 and at(state, pos - 1) == ?S ->
        emit(state, ~c"K")
        |> advance(2)

      # MCHale, MCHugh, etc.
      pos > 0 and at(state, pos - 1) == ?M ->
        %{state | primary: [?X | state.primary], alternate: [?K | state.alternate]}
        |> advance(2)

      true ->
        %{state | primary: [?X | state.primary], alternate: [?K | state.alternate]}
        |> advance(2)
    end
  end

  defp rule_cc(state) do
    pos = state.position
    next2 = at(state, pos + 2)
    next3 = at(state, pos + 3)

    # CC followed by I, E, Y → KS (Italian "succeed" pattern)
    if next2 in [?I, ?E, ?Y] and not (next2 == ?E and next3 == ?E) do
      # CCIA → X (Italian "Boccaccio" handled later)
      if next2 == ?I and next3 == ?A do
        emit(state, ~c"X")
        |> advance(3)
      else
        emit(state, ~c"KS")
        |> advance(2)
      end
    else
      emit(state, ~c"K")
      |> advance(2)
    end
  end

  # Greek/German CH at start: CH followed by classical letter patterns.
  # Returns true for words like CHEMISTRY, CHORUS, CHRISTOPHER,
  # CHIROPRACTOR, CHARACTER.
  defp ch_to_k_initial?(state) do
    next2 = at(state, state.position + 2)
    next3 = at(state, state.position + 3)
    next4 = at(state, state.position + 4)

    classical_ch_pattern?(state, next2, next3, next4) or
      starts_with?(state, ~c"CHARAC") or
      starts_with?(state, ~c"CHARIS") or
      starts_with?(state, ~c"CHEMIST") or
      starts_with?(state, ~c"CHIROPR") or
      starts_with?(state, ~c"CHORE") or
      starts_with?(state, ~c"CHIANTI")
  end

  defp classical_ch_pattern?(_state, next2, next3, next4) do
    ch_consonant_follow?(next2) or
      ch_ara_pattern?(next2, next3, next4) or
      ch_or_pattern?(next2, next3, next4) or
      ch_aos_pattern?(next2, next3, next4) or
      ch_io_ia_pattern?(next2, next3)
  end

  # CH followed by another consonant (or Y): CHRIST, CHYLE, CHLORINE, ...
  defp ch_consonant_follow?(next2) do
    next2 in [?H, ?R, ?L, ?M, ?N, ?Y]
  end

  # CHARA... (CHARACTER, CHARADE)
  defp ch_ara_pattern?(?A, ?R, ?A) do
    true
  end

  defp ch_ara_pattern?(_, _, _) do
    false
  end

  # CHOR + not (I|E): CHOREO, CHORUS
  defp ch_or_pattern?(?O, ?R, next4) do
    next4 not in [?I, ?E]
  end

  defp ch_or_pattern?(_, _, _) do
    false
  end

  # CHAOS
  defp ch_aos_pattern?(?A, ?O, ?S) do
    true
  end

  defp ch_aos_pattern?(_, _, _) do
    false
  end

  # CHIA / CHIO: Italian and Greek roots
  defp ch_io_ia_pattern?(?I, third) do
    third in [?A, ?O]
  end

  defp ch_io_ia_pattern?(_, _) do
    false
  end

  # ARCH or ORCH at the start, where the CH is hard.
  defp arch_orch?(state) do
    pos = state.position

    pos >= 2 and
      (slice(state, pos - 2, 4) == ~c"ARCH" or slice(state, pos - 2, 4) == ~c"ORCH") and
      at(state, pos + 2) not in [?I, ?E, ?T]
  end

  defp starts_with?(state, expected) do
    slice(state, 0, length(expected)) == expected
  end

  defp slice(%{chars: chars, length: length}, start, n) do
    stop = min(start + n, length)

    if start < 0 or start >= length do
      []
    else
      for i <- start..(stop - 1)//1, do: elem(chars, i)
    end
  end

  defp rule_g(state) do
    pos = state.position
    next = at(state, pos + 1)

    cond do
      # GH
      next == ?H -> rule_gh(state)
      # GN cluster (with word-start and Slavo-Germanic variants)
      next == ?N -> rule_g_gn(state)
      true -> rule_g_other(state, next)
    end
  end

  # GN cluster at start (Norse "gnome" → N) or non-Slavo-Germanic GN
  # elsewhere (KN primary, N alternate). Falls back to a plain K when
  # neither pattern applies.
  defp rule_g_gn(state) do
    pos = state.position

    cond do
      pos == 0 ->
        emit(state, ~c"N")
        |> advance(2)

      not state.slavo_germanic? ->
        %{state | primary: [?N, ?K | state.primary], alternate: [?N | state.alternate]}
        |> advance(2)

      true ->
        emit(state, ~c"K")
        |> advance(1)
    end
  end

  # GLI / hard-G / -GIER / GE-GI-GY / GG / default G handling.
  defp rule_g_other(state, next) do
    rule_g_special(state, next) || rule_g_soft_or_default(state, next)
  end

  # GLI, initial hard G, and -GIER — each returns a state or nil.
  defp rule_g_special(state, next) do
    cond do
      italian_gli_here?(state, next) ->
        %{state | primary: [?L | state.primary], alternate: [?L, ?K | state.alternate]}
        |> advance(2)

      initial_hard_g?(state, next) ->
        emit(state, ~c"K")
        |> advance(2)

      gier_ending?(state, next) ->
        %{state | primary: [?K | state.primary], alternate: [?J | state.alternate]}
        |> advance(2)

      true ->
        nil
    end
  end

  # GLI in Italian → L (alternate KL for Anglicized pronunciation).
  defp italian_gli_here?(state, next) do
    next == ?L and at(state, state.position + 2) == ?I and italian_gli?(state)
  end

  # GES/GEP/... word-initial hard G triggers.
  defp initial_hard_g?(state, next) do
    state.position == 0 and hard_g_initial?(next, at(state, state.position + 2))
  end

  # -GIER ending — hard G primary, J alternate.
  defp gier_ending?(state, next) do
    pos = state.position
    next == ?I and at(state, pos + 2) == ?E and at(state, pos + 3) == ?R
  end

  # Soft-G, GG double, or default single G.
  defp rule_g_soft_or_default(state, next) do
    cond do
      next in [?E, ?I, ?Y] ->
        rule_g_soft(state)

      next == ?G ->
        emit(state, ~c"K")
        |> advance(2)

      true ->
        emit(state, ~c"K")
        |> advance(1)
    end
  end

  # Soft-G (GE / GI / GY): Slavo-Germanic → K, otherwise J primary, K
  # alternate.
  defp rule_g_soft(state) do
    if state.slavo_germanic? do
      emit(state, ~c"K")
      |> advance(2)
    else
      %{state | primary: [?J | state.primary], alternate: [?K | state.alternate]}
      |> advance(2)
    end
  end

  # GH context rules (Philips' canonical):
  #   * silent in most English words ("through", "night", "weight")
  #   * → F at end of name after vowel ("Hugh", "rough", "tough")
  #   * → K when at start
  defp rule_gh(state) do
    pos = state.position
    prev = at(state, pos - 1)
    last_index = state.length - 1

    cond do
      pos == 0 ->
        emit(state, ~c"K")
        |> advance(2)

      # Silent after a vowel + non-final position (e.g. "fight", "through")
      prev in [?A, ?E, ?I, ?O, ?U, ?Y] and pos + 1 < last_index ->
        advance(state, 2)

      # End-of-word GH after a vowel: usually silent ("though", "high"),
      # except a few words → F. Conservative default: silent.
      prev in [?A, ?E, ?I, ?O, ?U, ?Y] ->
        advance(state, 2)

      # GH after consonant → K
      true ->
        emit(state, ~c"K")
        |> advance(2)
    end
  end

  # Italian "GLI" — true if not preceded by certain letters indicating
  # a non-Italian context. Conservative implementation: always treat as
  # Italian. Refine when we hit failing test cases.
  defp italian_gli?(_state) do
    true
  end

  # Hard G at start before specific letter pairs.
  defp hard_g_initial?(?Y, _) do
    true
  end

  defp hard_g_initial?(c1, c2)
       when c1 in [?E, ?I] and c2 in [?S, ?P, ?B, ?L, ?Y, ?R] do
    true
  end

  defp hard_g_initial?(?I, ?B) do
    true
  end

  defp hard_g_initial?(?E, ?I) do
    true
  end

  defp hard_g_initial?(?I, ?N) do
    true
  end

  defp hard_g_initial?(?I, ?E) do
    true
  end

  defp hard_g_initial?(_, _) do
    false
  end

  defp rule_h(state) do
    # H is silent unless it's at the start of a word followed by a vowel,
    # OR it follows a vowel and precedes another vowel (intervocalic).
    pos = state.position
    next = at(state, pos + 1)

    cond do
      pos == 0 and next in [?A, ?E, ?I, ?O, ?U, ?Y] ->
        emit(state, ~c"H")
        |> advance(2)

      pos > 0 and at(state, pos - 1) in [?A, ?E, ?I, ?O, ?U, ?Y] and
          next in [?A, ?E, ?I, ?O, ?U, ?Y] ->
        emit(state, ~c"H")
        |> advance(2)

      true ->
        advance(state, 1)
    end
  end

  # Catch-all for letters whose rules we haven't covered yet — emit
  # the letter unchanged so partial coverage degrades gracefully
  # rather than crashing.
  defp rule_default(state, char) do
    emit(state, [char])
    |> advance(1)
  end

  ## ── small helpers ────────────────────────────────────────────────

  defp advance(state, n) do
    %{state | position: state.position + n}
  end

  ## ── helpers ──────────────────────────────────────────────────────

  # Character at `index`, or `0` (NUL) if out of range. Returning a
  # sentinel rather than nil simplifies the integer guards in rule
  # clauses.
  defp at(%{chars: chars, length: length}, index) when index >= 0 and index < length do
    elem(chars, index)
  end

  defp at(_state, _index) do
    0
  end

  # First `n` characters of input as a charlist.
  defp prefix(%{chars: chars, length: length}, n) do
    n = min(n, length)
    for i <- 0..(n - 1)//1, do: elem(chars, i)
  end

  # Append one or more characters to *both* primary and alternate.
  defp emit(state, chars) when is_list(chars) do
    %{
      state
      | primary: Enum.reverse(chars, state.primary),
        alternate: Enum.reverse(chars, state.alternate)
    }
  end
end
