defmodule Text.Cache do
  @moduledoc """
  The supervised cache behind the language tables and model servings
  that `text` loads on first use.

  `Text.WordFreq`, `Text.Lemma` and `Text.Hyphenation` load a table per
  language the first time it is asked for, `Text.Emoji.add_emoji/1` and
  `Text.Truecase.add_terms/1` add entries at runtime, and `Text.POS`,
  `Text.NER`, `Text.Sentiment` and `Text.WordCloud` build a
  Bumblebee serving per model. All of them keep what they build in one
  ETS table owned by this process.

  A table is stored one row per entry, so a lookup copies a single value
  out of ETS rather than a whole table. A language with no data is
  remembered as missing for a minute, so a call for it does not retry a
  download on every call.

  ### Supervision

  The `:text` application starts this process under its own supervisor,
  so a host that adds the dependency has it running with nothing more to
  do.

  A host that wants to own the supervision sets the dependency to
  `runtime: false`, so the `:text` application is not started, and lists
  `Text.Cache` in its own supervision tree:

  ```elixir
  # mix.exs
  {:text, "~> 1.2", runtime: false}

  # application.ex
  children = [
    Text.Cache
  ]
  ```

  Without the process every function still works: tables are loaded for
  each call and servings built for each call, which is correct but slow.

  """

  use GenServer

  @table __MODULE__

  # How long a language with no data is remembered as missing.
  @missing_retry_after_ms 60_000

  defmodule Table do
    @moduledoc false

    # A handle on a loaded table: either rows in the cache under a
    # generation, or the data itself when the cache is not running.
    defstruct [:generation, :data, meta: %{}]

    @type t :: %__MODULE__{
            generation: integer() | nil,
            data: %{optional(atom()) => map()} | nil,
            meta: map()
          }
  end

  @typedoc "The data a loader returns: named maps, and a map of scalars."
  @type data :: %{maps: %{optional(atom()) => map()}, meta: map()}

  @doc """
  Starts the cache and links it to the caller.

  ### Arguments

  * `options` is a keyword list of options.

  ### Options

  No options are defined; the argument is accepted so that `Text.Cache`
  can be listed as a child.

  ### Returns

  * `{:ok, pid}`, or

  * `{:error, reason}` as for `GenServer.start_link/3`, for example when
    the cache is already running.

  ### Example

  ```elixir
  children = [Text.Cache]
  Supervisor.start_link(children, strategy: :one_for_one)
  ```

  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(options \\ []) do
    GenServer.start_link(__MODULE__, options, name: __MODULE__)
  end

  @impl GenServer
  def init(_options) do
    _table = :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    {:ok, nil}
  end

  @doc """
  Returns whether the cache is running.

  ### Returns

  * `true` when the cache's table exists, `false` otherwise.

  ### Example

      iex> Text.Cache.running?()
      true

  """
  @spec running?() :: boolean()
  def running? do
    :ets.whereis(@table) != :undefined
  end

  @doc false
  # `:ok` when the cache is running, for functions that only make sense
  # with somewhere to keep what they load.
  @spec require_running() :: :ok | {:error, Exception.t()}
  def require_running do
    if running?() do
      :ok
    else
      {:error,
       RuntimeError.exception("Text.Cache is not running, so there is nowhere to keep the table")}
    end
  end

  @doc false
  # The value cached under `key`.
  @spec fetch(term()) :: {:ok, term()} | :error
  def fetch(key) do
    if running?() do
      case :ets.lookup(@table, key) do
        [{^key, value}] -> {:ok, value}
        [] -> :error
      end
    else
      :error
    end
  end

  @doc false
  # Caches `value` under `key`. Does nothing when the cache is not
  # running.
  @spec put(term(), term()) :: :ok
  def put(key, value) do
    put_many([{key, value}])
  end

  @doc false
  @spec put_many([{term(), term()}]) :: :ok
  def put_many(entries) do
    if running?() do
      true = :ets.insert(@table, entries)
    end

    :ok
  end

  @doc false
  # Removes the value cached under `key`.
  @spec delete(term()) :: :ok
  def delete(key) do
    if running?() do
      true = :ets.delete(@table, key)
    end

    :ok
  end

  @doc false
  # Removes every key matching `{tag, :_}`.
  @spec delete_tagged(term()) :: :ok
  def delete_tagged(tag) do
    if running?() do
      true = :ets.match_delete(@table, {{tag, :_}, :_})
    end

    :ok
  end

  @doc false
  # The table `owner` keeps under `name`, loading it with `loader` when
  # it is not cached. `loader` returns `{:ok, data}` or anything else
  # for a table with no data, which is remembered as missing for a
  # minute.
  @spec table(module(), term(), (-> {:ok, data()} | term())) :: {:ok, Table.t()} | :error
  def table(owner, name, loader) do
    if running?() do
      cached_table(owner, name, loader)
    else
      uncached_table(loader)
    end
  end

  @doc false
  # The table `owner` keeps under `name`, when it is cached. Never
  # loads.
  @spec cached(module(), term()) :: {:ok, Table.t()} | :error
  def cached(owner, name) do
    case fetch({:table, owner, name}) do
      {:ok, {:loaded, generation, meta}} -> {:ok, %Table{generation: generation, meta: meta}}
      _missing_or_absent -> :error
    end
  end

  @doc false
  # Stores `data` as the table `owner` keeps under `name`, replacing
  # any table already there. Returns the table, which holds the data
  # itself when the cache is not running.
  @spec store(module(), term(), data()) :: Table.t()
  def store(owner, name, %{maps: maps, meta: meta}) do
    if running?() do
      generation = System.unique_integer([:positive, :monotonic])

      rows =
        for {map_name, map} <- maps, {key, value} <- map do
          {{generation, map_name, key}, value}
        end

      previous = fetch({:table, owner, name})
      true = :ets.insert(@table, rows)
      true = :ets.insert(@table, {{:table, owner, name}, {:loaded, generation, meta}})
      delete_generation(previous)
      %Table{generation: generation, meta: meta}
    else
      %Table{data: maps, meta: meta}
    end
  end

  @doc false
  # The value under `key` in the map `map_name` of `table`.
  @spec get(Table.t(), atom(), term(), term()) :: term()
  def get(%Table{data: nil, generation: generation}, map_name, key, default) do
    case :ets.lookup(@table, {generation, map_name, key}) do
      [{_key, value}] -> value
      [] -> default
    end
  rescue
    # The table belongs to another process: it is gone if the cache
    # stopped after the handle was taken.
    ArgumentError -> default
  end

  def get(%Table{data: data}, map_name, key, default) do
    data
    |> Map.get(map_name, %{})
    |> Map.get(key, default)
  end

  @doc false
  # The whole map `map_name` of `table`. Walks every row of the table,
  # so it is for functions that return a whole table.
  @spec to_map(Table.t(), atom()) :: map()
  def to_map(%Table{data: nil, generation: generation}, map_name) do
    @table
    |> :ets.match({{generation, map_name, :"$1"}, :"$2"})
    |> Map.new(fn [key, value] -> {key, value} end)
  rescue
    ArgumentError -> %{}
  end

  def to_map(%Table{data: data}, map_name) do
    Map.get(data, map_name, %{})
  end

  # ---- internal -----------------------------------------------------------

  defp cached_table(owner, name, loader) do
    case fetch({:table, owner, name}) do
      {:ok, {:loaded, generation, meta}} ->
        {:ok, %Table{generation: generation, meta: meta}}

      {:ok, {:missing, since}} ->
        retry_missing(owner, name, loader, since)

      :error ->
        load(owner, name, loader)
    end
  end

  defp retry_missing(owner, name, loader, since) do
    if System.monotonic_time(:millisecond) - since >= @missing_retry_after_ms do
      load(owner, name, loader)
    else
      :error
    end
  end

  defp load(owner, name, loader) do
    case loader.() do
      {:ok, data} ->
        {:ok, store(owner, name, data)}

      _no_data ->
        put({:table, owner, name}, {:missing, System.monotonic_time(:millisecond)})
        :error
    end
  end

  defp uncached_table(loader) do
    case loader.() do
      {:ok, %{maps: maps, meta: meta}} -> {:ok, %Table{data: maps, meta: meta}}
      _no_data -> :error
    end
  end

  defp delete_generation({:ok, {:loaded, generation, _meta}}) do
    true = :ets.match_delete(@table, {{generation, :_, :_}, :_})
    :ok
  end

  defp delete_generation(_previous) do
    :ok
  end
end
