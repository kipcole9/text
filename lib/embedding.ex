defmodule Text.Embedding do
  @moduledoc """
  Word embeddings — load pre-trained vectors and compute similarity,
  nearest neighbours, and analogies.

  Designed around the fastText `.vec` text format used by the
  pre-trained vectors that Facebook publishes for ~157 languages
  (Common Crawl + Wikipedia, 300-dimensional, available from
  <https://fasttext.cc/docs/en/crawl-vectors.html>). The format is
  also produced by word2vec and GloVe with `--save-format text`,
  so any of those work too.

  ### File format

  fastText `.vec` is a UTF-8 text file:

  * Line 1: two integers separated by a space — `n dim` where `n` is
    the number of vectors and `dim` is the vector dimensionality.

  * Lines 2..n+1: a token followed by `dim` space-separated floats.
    The token is everything before the first space; values may
    contain scientific notation.

  ### Memory

  A typical fastText `.vec` for a single language is several gigabytes
  (English Common Crawl: ~7 GB). Loading it eagerly with `load/2`
  materialises the entire vector table as an `Nx` tensor of shape
  `{n, dim}`. For deployment where memory is tight, prefer the
  quantised binary format used by `lid.176.ftz` (not yet supported in
  this module) or load only a relevant subset of the vocabulary via
  `:filter`.

  ### Quick tour

      {:ok, emb} = Text.Embedding.load("path/to/cc.en.300.vec")

      Text.Embedding.vector(emb, "king")
      #=> #Nx.Tensor<f32[300] [...]>

      Text.Embedding.similarity(emb, "king", "queen")
      #=> 0.84...

      Text.Embedding.nearest(emb, "king", k: 3)
      #=> [{"queen", 0.84}, {"prince", 0.79}, {"monarch", 0.77}]

      Text.Embedding.analogy(emb, "king", "man", "woman", k: 1)
      #=> [{"queen", 0.71}]

  ### Cosine similarity

  All similarity functions in this module use cosine similarity by
  default — the dot product of two L2-normalised vectors. The
  implementation pre-normalises the embedding matrix at load time
  so per-query cost is one `Nx.dot` against a `{n, dim}` matrix.

  """

  defstruct [:vocab, :index_to_token, :vectors, :norms, :dim, :n]

  @type t :: %__MODULE__{
          # Token → row index in the matrix.
          vocab: %{String.t() => non_neg_integer()},
          # Row index → token (for nearest/analogy reverse lookups).
          index_to_token: %{non_neg_integer() => String.t()},
          # Raw embedding matrix, shape {n, dim}, type {:f, 32}.
          vectors: Nx.Tensor.t(),
          # L2-normalised matrix, shape {n, dim}, type {:f, 32}.
          # Cached so cosine queries are a single dot product.
          norms: Nx.Tensor.t(),
          dim: pos_integer(),
          n: non_neg_integer()
        }

  @doc """
  Loads embeddings from a `.vec` file.

  ### Arguments

  * `path` is the path to a fastText- or word2vec-style `.vec` text
    file.

  ### Options

  * `:filter` — a list or `MapSet` of tokens to keep. When given,
    only vectors whose token is in the filter are loaded. Useful for
    cutting memory by an order of magnitude when you only need a
    domain-specific vocabulary.

  * `:max_tokens` — load at most this many tokens (regardless of
    `:filter`). Useful for testing or a quick top-N baseline.

  ### Returns

  * `{:ok, %Text.Embedding{}}` on success.

  * `{:error, reason}` if the file is missing or malformed: a file
    error such as `:enoent`, `:malformed_header` (the header is not
    two integers with a dimension of at least `1`), `:empty` (no
    vector was read), or `:invalid_path` when `path` is not a string
    or charlist.

  Lines whose token is not valid UTF-8, or that do not hold `dim`
  numbers, are skipped. Unknown options, and options with an invalid
  value, are ignored and the default applies.

  ### Examples

  ```elixir
  {:ok, embeddings} = Text.Embedding.load("path/to/cc.en.300.vec")

  {:ok, embeddings} =
    Text.Embedding.load("path/to/cc.en.300.vec", max_tokens: 50_000)

  {:ok, embeddings} =
    Text.Embedding.load("path/to/cc.en.300.vec", filter: ["king", "queen", "man", "woman"])
  ```

  """
  @spec load(Path.t(), keyword()) :: {:ok, t()} | {:error, term()}
  def load(path, options \\ []) do
    options = Text.Options.keyword(options)

    filter =
      options
      |> Keyword.get(:filter, nil)
      |> normalise_filter()

    max_tokens = Text.Options.get(options, :max_tokens, :infinity, &max_tokens?/1)

    with {:ok, path} <- valid_path(path),
         {:ok, file} <- File.open(path, [:read, :binary, :read_ahead]) do
      try do
        header = IO.binread(file, :line)

        case parse_header(header) do
          {:ok, _declared_n, dim} ->
            {tokens, vector_lists} = read_vectors(file, dim, filter, max_tokens)
            build_struct(tokens, vector_lists, dim)

          :error ->
            {:error, :malformed_header}
        end
      after
        File.close(file)
      end
    end
  end

  @doc """
  Returns the vector for `token`, or `nil` if the token is not in the
  vocabulary.

  ### Arguments

  * `embeddings` is a loaded `t:Text.Embedding.t/0` struct.

  * `token` is the token whose vector to return.

  ### Returns

  * An `Nx.Tensor` of shape `{dim}` for a token in the vocabulary.

  * `nil` if the token is not in the vocabulary, or `embeddings` is
    not a `t:Text.Embedding.t/0`.

  ### Examples

      vector = Text.Embedding.vector(embeddings, "king")
      # => #Nx.Tensor<f32[300] [...]>

      Text.Embedding.vector(embeddings, "no-such-word")
      # => nil

  """
  @spec vector(t(), String.t()) :: Nx.Tensor.t() | nil
  def vector(%__MODULE__{} = embeddings, token) do
    case Map.fetch(embeddings.vocab, token) do
      {:ok, idx} ->
        row(embeddings.vectors, idx)

      :error ->
        nil
    end
  end

  def vector(_embeddings, _token) do
    nil
  end

  @doc """
  Returns the cosine similarity between two tokens.

  ### Arguments

  * `embeddings` is a loaded `t:Text.Embedding.t/0` struct.

  * `a` and `b` are the two tokens to compare.

  ### Returns

  * A float in `[-1.0, +1.0]`.

  * `nil` if either token is missing from the vocabulary, or
    `embeddings` is not a `t:Text.Embedding.t/0`.

  ### Examples

      Text.Embedding.similarity(emb, "king", "queen")
      # => 0.84
      Text.Embedding.similarity(emb, "king", "carrot")
      # => 0.18

  """
  @spec similarity(t(), String.t(), String.t()) :: float() | nil
  def similarity(%__MODULE__{} = embeddings, a, b) do
    case token_indices(embeddings, [a, b]) do
      {:ok, [index_a, index_b]} ->
        embeddings.norms
        |> row(index_a)
        |> Nx.dot(row(embeddings.norms, index_b))
        |> Nx.to_number()

      :error ->
        nil
    end
  end

  def similarity(_embeddings, _a, _b) do
    nil
  end

  @doc """
  Returns the `:k` nearest neighbours of `token` by cosine similarity.

  The token itself is excluded from the result.

  ### Arguments

  * `token` — a string.

  ### Options

  * `:k` — number of neighbours to return, a non-negative integer.
    Defaults to `10`; an invalid value takes the default.

  ### Returns

  * A list of `{token, similarity}` pairs sorted by similarity
    descending. Returns `[]` if the token is not in the vocabulary,
    or `embeddings` is not a `t:Text.Embedding.t/0`.

  ### Examples

      Text.Embedding.nearest(emb, "king", k: 3)
      # => [{"queen", 0.84}, {"prince", 0.79}, {"monarch", 0.77}]

  """
  @spec nearest(t(), String.t(), keyword()) :: [{String.t(), float()}]
  def nearest(embeddings, token, options \\ [])

  def nearest(%__MODULE__{} = embeddings, token, options) do
    k = neighbour_count(options, 10)

    case Map.fetch(embeddings.vocab, token) do
      :error ->
        []

      {:ok, idx} ->
        top_k_against(embeddings, row(embeddings.norms, idx), k, [idx])
    end
  end

  def nearest(_embeddings, _token, _options) do
    []
  end

  @doc """
  Returns the top `:k` candidates for the analogy `a : b :: c : ?`.

  Computes the query vector as `b - a + c`, normalises it, and finds
  the nearest neighbours by cosine similarity. The three input tokens
  are excluded from the result, since the most-similar vector to
  `b - a + c` is almost always one of them.

  ### Arguments

  * `a`, `b`, `c` — the three tokens framing the analogy. All three
    must be in the vocabulary; if any is missing, the function
    returns `[]`.

  ### Options

  * `:k` — number of candidates to return, a non-negative integer.
    Defaults to `1`; an invalid value takes the default.

  ### Returns

  * A list of `{token, similarity}` pairs sorted by similarity
    descending. `[]` when `embeddings` is not a
    `t:Text.Embedding.t/0`.

  ### Examples

      Text.Embedding.analogy(emb, "king", "man", "woman", k: 3)
      # => [{"queen", 0.71}, {"princess", 0.62}, ...]

  """
  @spec analogy(t(), String.t(), String.t(), String.t(), keyword()) ::
          [{String.t(), float()}]
  def analogy(embeddings, a, b, c, options \\ [])

  def analogy(%__MODULE__{} = embeddings, a, b, c, options) do
    k = neighbour_count(options, 1)

    case token_indices(embeddings, [a, b, c]) do
      {:ok, [index_a, index_b, index_c] = indices} ->
        query =
          embeddings.vectors
          |> row(index_b)
          |> Nx.subtract(row(embeddings.vectors, index_a))
          |> Nx.add(row(embeddings.vectors, index_c))
          |> l2_normalize()

        top_k_against(embeddings, query, k, indices)

      :error ->
        []
    end
  end

  def analogy(_embeddings, _a, _b, _c, _options) do
    []
  end

  @doc """
  Returns the size of the loaded vocabulary.

  ### Arguments

  * `embeddings` is a loaded `t:Text.Embedding.t/0` struct.

  ### Returns

  * A non-negative integer — the number of tokens in the vocabulary.
    `0` when `embeddings` is not a `t:Text.Embedding.t/0`.

  ### Examples

  ```elixir
  Text.Embedding.size(embeddings)
  #=> 2_000_000
  ```

  """
  @spec size(t()) :: non_neg_integer()
  def size(%__MODULE__{n: n}) when is_integer(n) do
    n
  end

  def size(_embeddings) do
    0
  end

  # ---- internal: file parsing -------------------------------------------

  defp parse_header(line) when is_binary(line) do
    fields =
      line
      |> String.trim()
      |> String.split()

    case fields do
      [n_string, dim_string] ->
        header_sizes(Integer.parse(n_string), Integer.parse(dim_string))

      _ ->
        :error
    end
  end

  defp parse_header(_) do
    :error
  end

  defp header_sizes({n, ""}, {dim, ""}) when n >= 0 and dim >= 1 do
    {:ok, n, dim}
  end

  defp header_sizes(_n, _dim) do
    :error
  end

  defp read_vectors(file, dim, filter, max_tokens) do
    Stream.repeatedly(fn -> IO.binread(file, :line) end)
    |> Stream.take_while(&non_empty_binary?/1)
    |> Stream.flat_map(fn line ->
      case parse_vector_line(line, dim) do
        {:ok, token, vector} -> [{token, vector}]
        :error -> []
      end
    end)
    |> Stream.filter(fn {token, _vec} -> is_nil(filter) or token in filter end)
    |> take_or_all(max_tokens)
    |> Enum.unzip()
  end

  defp non_empty_binary?(line) do
    is_binary(line) and line != ""
  end

  defp take_or_all(stream, :infinity) do
    stream
  end

  defp take_or_all(stream, n) do
    Stream.take(stream, n)
  end

  defp parse_vector_line(line, dim) do
    parts =
      line
      |> String.trim_trailing("\n")
      |> String.split(" ", parts: dim + 1)

    case parts do
      [token | values] when length(values) == dim ->
        parse_token_floats(values, token)

      _ ->
        :error
    end
  end

  defp parse_token_floats(values, token) do
    if String.valid?(token) do
      parse_floats(values, token, [])
    else
      :error
    end
  end

  defp parse_floats([], token, floats) do
    {:ok, token, Enum.reverse(floats)}
  end

  defp parse_floats([value | rest], token, floats) do
    case Float.parse(value) do
      {float, ""} -> parse_floats(rest, token, [float | floats])
      _other -> :error
    end
  end

  # ---- internal: struct construction ------------------------------------

  defp build_struct([], _vector_lists, _dim) do
    {:error, :empty}
  end

  defp build_struct(tokens, vector_lists, dim) do
    n = length(tokens)

    vectors =
      vector_lists
      |> List.flatten()
      |> Nx.tensor(type: {:f, 32})
      |> Nx.reshape({n, dim})

    norms = l2_normalize_rows(vectors)

    vocab =
      tokens
      |> Enum.with_index()
      |> Map.new()

    index_to_token =
      tokens
      |> Enum.with_index()
      |> Map.new(fn {token, idx} -> {idx, token} end)

    {:ok,
     %__MODULE__{
       vocab: vocab,
       index_to_token: index_to_token,
       vectors: vectors,
       norms: norms,
       dim: dim,
       n: n
     }}
  end

  defp normalise_filter(%MapSet{} = set) do
    set
  end

  defp normalise_filter(list) when is_list(list) do
    list
    |> Text.Options.strings()
    |> MapSet.new()
  end

  defp normalise_filter(_filter) do
    nil
  end

  defp max_tokens?(max_tokens) do
    max_tokens == :infinity or (is_integer(max_tokens) and max_tokens >= 0)
  end

  defp valid_path(path) when is_binary(path) do
    if String.valid?(path) do
      {:ok, path}
    else
      {:error, :invalid_path}
    end
  end

  defp valid_path(path) when is_list(path) do
    if charlist?(path) do
      {:ok, List.to_string(path)}
    else
      {:error, :invalid_path}
    end
  end

  defp valid_path(_path) do
    {:error, :invalid_path}
  end

  defp charlist?([]) do
    true
  end

  defp charlist?([char | rest]) when is_integer(char) and char in 0..0x10FFFF do
    charlist?(rest)
  end

  defp charlist?(_other) do
    false
  end

  defp neighbour_count(options, default) do
    options
    |> Text.Options.keyword()
    |> Text.Options.get(:k, default, &non_negative_integer?/1)
  end

  defp non_negative_integer?(value) do
    is_integer(value) and value >= 0
  end

  # ---- internal: similarity helpers -------------------------------------

  defp l2_normalize_rows(matrix) do
    norms =
      matrix
      |> Nx.pow(2)
      |> Nx.sum(axes: [1], keep_axes: true)
      |> Nx.sqrt()
      |> Nx.add(1.0e-12)

    Nx.divide(matrix, norms)
  end

  defp l2_normalize(vector) do
    norm =
      vector
      |> Nx.pow(2)
      |> Nx.sum()
      |> Nx.sqrt()
      |> Nx.add(1.0e-12)

    Nx.divide(vector, norm)
  end

  # Dialyzer doesn't trace the opacity of the runtime-constructed
  # MapSet through the `Enum.reject/2` boundary.
  @dialyzer {:nowarn_function, top_k_against: 4}
  # The indices of `tokens` in the vocabulary, or `:error` if any of them
  # is not in it.
  defp token_indices(%__MODULE__{vocab: vocab}, tokens) do
    indices = Enum.map(tokens, &Map.get(vocab, &1))

    if Enum.any?(indices, &is_nil/1) do
      :error
    else
      {:ok, indices}
    end
  end

  defp row(matrix, index) do
    matrix
    |> Nx.slice_along_axis(index, 1, axis: 0)
    |> Nx.squeeze(axes: [0])
  end

  defp top_k_against(%__MODULE__{} = embeddings, normalised_query, k, exclude_indices) do
    sims =
      Nx.dot(embeddings.norms, normalised_query)
      |> Nx.to_list()

    exclude = MapSet.new(exclude_indices)

    sims
    |> Enum.with_index()
    |> Enum.reject(fn {_sim, idx} -> MapSet.member?(exclude, idx) end)
    |> Enum.sort_by(fn {sim, _idx} -> -sim end)
    |> Enum.take(k)
    |> Enum.map(fn {sim, idx} -> {Map.fetch!(embeddings.index_to_token, idx), sim} end)
  end
end
