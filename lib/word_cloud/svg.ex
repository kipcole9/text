defmodule Text.WordCloud.SVG do
  @moduledoc """
  Renders a laid-out word cloud as an SVG string.

  Takes the output of `Text.WordCloud.Layout.layout/2` and produces a
  self-contained SVG document. The result is a string suitable for
  writing to a `.svg` file, embedding inline in HTML, or piping to a
  rasteriser for PNG/PDF export. No DOM, no NIFs, no runtime
  dependencies — just text concatenation.

  ### Colour palettes

  Per-word colour comes from a pluggable `:palette` option:

  * **A list of colour inputs** — hex strings, CSS named colours, or
    anything `Color.new/1` accepts (when the optional `:color`
    dependency is present). Without `:color`, only hex strings (`"#rrggbb"`
    or `"#rgb"`) are accepted directly.

  * **A `Color.Palette.Tonal` struct** — uses its stops as the
    palette. Higher-weight terms map to darker (or lighter, configurable)
    stops.

  * **A `Color.Palette.Theme` struct** — uses the theme's `:primary`
    scale; same mapping rules as `:tonal`.

  * **`nil`** *(default)* — every term renders in a single fill colour
    (`:fill` option, default `"#1f2937"`).

  ### Mapping strategy

  The `:color_strategy` option controls how each term picks a colour
  from the palette:

  * `:by_weight` *(default)* — terms are sorted by weight descending
    and mapped onto the palette stops in order. The top-weighted term
    gets the first palette colour. With a tonal scale you typically
    want `:by_weight, palette_direction: :descending` so the highest-
    weighted term gets the *darkest* stop.

  * `:by_index` — round-robin through the palette in placement order.

  * `:by_hash` — `:erlang.phash2(term, palette_size)` so identical
    terms always pick the same colour across runs.

  ### Background

  By default the SVG has no background. Pass `:background` (any colour
  input) to render a `<rect>` filling the canvas before the words.

  ### Fonts

  SVG itself doesn't embed font files; the rendered file references
  `:font_family` (default `"sans-serif"`). For a self-contained PDF or
  PNG you'll typically want to pass a specific webfont stack and pair
  it with a `:font_metrics` callback in the layout step that consults
  metrics for that exact font.

  """

  # `Color` is an optional dependency; `normalise_color/1` only calls
  # `Color.to_hex/1` after a runtime `Code.ensure_loaded?(Color)` check.
  @compile {:no_warn_undefined, [Color, Color.SRGB, Color.Palette.Tonal, Color.Palette.Theme]}

  @default_fill "#1f2937"
  @strategies [:by_weight, :by_index, :by_hash]
  @directions [:ascending, :descending]
  @hex_color ~r/\A#(?:[[:xdigit:]]{3,4}|[[:xdigit:]]{6}|[[:xdigit:]]{8})\z/

  @type placement :: Text.WordCloud.Layout.placement()
  @type color_input :: String.t() | struct() | atom() | tuple()

  @typedoc """
  How term weights map onto palette colours.
  """
  @type strategy :: :by_weight | :by_index | :by_hash

  @typedoc """
  Direction of the palette traversal under `:by_weight`. `:ascending`
  walks the palette in its natural order (typically light → dark);
  `:descending` reverses it (dark → light), the more common choice for
  reading clouds where higher-weighted = "darker".

  """
  @type palette_direction :: :ascending | :descending

  @doc """
  Renders `placements` as an SVG string.

  ### Arguments

  * `placements` is a list of placement maps as returned by
    `Text.WordCloud.Layout.layout/2`.

  ### Options

  * `:width` — canvas width in pixels. Default `800`.

  * `:height` — canvas height in pixels. Default `600`.

  * `:palette` — colour source: a list of colour inputs, a
    `Color.Palette.Tonal` struct, a `Color.Palette.Theme` struct, or
    `nil` (single-colour rendering). Default `nil`.

  * `:color_strategy` — mapping strategy. One of `:by_weight`,
    `:by_index`, `:by_hash`. Default `:by_weight`.

  * `:palette_direction` — only used with `:by_weight` and a
    `Color.Palette.Tonal`/`Theme`. `:descending` (default) maps the
    top weight to the darkest stop; `:ascending` maps it to the
    lightest.

  * `:fill` — fallback fill colour for terms when no palette is given,
    or for terms that don't get a palette colour. Default `"#1f2937"`.

  * `:background` — colour input for a full-canvas `<rect>` background,
    or `nil` for transparent. Default `nil`.

  * `:font_family` — CSS font-family stack. Default `"sans-serif"`.

  * `:font_weight` — CSS font-weight value. Default `"600"`.

  Unknown options, and options with an invalid value, are ignored and
  the default applies. A colour that is neither a `#rgb`, `#rgba`,
  `#rrggbb` or `#rrggbbaa` hex string nor (with the optional `:color`
  dependency) a colour `Color.new/1` accepts is invalid: it is dropped
  from a palette, and an invalid `:fill` or `:background` takes the
  default. An unsupported palette struct renders in the single `:fill`
  colour.

  ### Returns

  * An SVG document as a binary string. The result starts with
    `<?xml version="1.0" encoding="UTF-8"?>` and is safe to write
    directly to a `.svg` file. Placements that are not maps with a
    valid string `:term` and numeric `:x`, `:y`, `:font_size`,
    `:rotation` and `:weight` are left out; with no valid placements
    the document is an empty canvas.

  ### Examples

      iex> placements = [
      ...>   %{term: "hello", weight: 1.0, count: 5, kind: :word,
      ...>     x: 200.0, y: 100.0, width: 60.0, height: 24.0,
      ...>     font_size: 24.0, rotation: 0}
      ...> ]
      iex> svg = Text.WordCloud.SVG.render(placements, width: 400, height: 200)
      iex> svg =~ "<svg"
      true
      iex> svg =~ "hello"
      true

  """
  @spec render([placement()], keyword()) :: String.t()
  def render(placements, options \\ []) do
    options = Text.Options.keyword(options)
    width = Text.Options.get(options, :width, 800, &positive_number?/1)
    height = Text.Options.get(options, :height, 600, &positive_number?/1)
    palette = Keyword.get(options, :palette)
    strategy = Text.Options.get(options, :color_strategy, :by_weight, @strategies)
    direction = Text.Options.get(options, :palette_direction, :descending, @directions)
    default_fill = normalise_color(Keyword.get(options, :fill)) || @default_fill
    background = normalise_color(Keyword.get(options, :background))
    font_family = Text.Options.get(options, :font_family, "sans-serif", &Text.Options.string?/1)
    font_weight = Text.Options.get(options, :font_weight, "600", &font_weight?/1)

    palette_colors = resolve_palette(palette, direction)
    coloured = assign_colors(valid_placements(placements), palette_colors, strategy, default_fill)

    body =
      [
        background_rect(background, width, height),
        Enum.map(coloured, &render_text(&1, font_family, to_string(font_weight)))
      ]
      |> :erlang.iolist_to_binary()

    """
    <?xml version="1.0" encoding="UTF-8"?>
    <svg xmlns="http://www.w3.org/2000/svg" width="#{width}" height="#{height}" viewBox="0 0 #{width} #{height}">
    #{body}</svg>
    """
  end

  # ---- option and placement validation ---------------------------------

  defp positive_number?(value) do
    is_number(value) and value > 0
  end

  defp font_weight?(weight) do
    (is_integer(weight) and weight >= 1 and weight <= 1000) or Text.Options.string?(weight)
  end

  # Walks the list by hand, so an improper list ends the walk instead
  # of raising.
  defp valid_placements([placement | rest]) do
    if placement?(placement) do
      [placement | valid_placements(rest)]
    else
      valid_placements(rest)
    end
  end

  defp valid_placements(_end_of_list) do
    []
  end

  defp placement?(%{term: term, x: x, y: y, font_size: size, rotation: rotation, weight: weight}) do
    Text.Options.string?(term) and Enum.all?([x, y, size, rotation, weight], &is_number/1)
  end

  defp placement?(_placement) do
    false
  end

  # ---- palette resolution ---------------------------------------------

  defp resolve_palette(list, _direction) when is_list(list) do
    valid_colors(list)
  end

  defp resolve_palette(%{__struct__: Color.Palette.Tonal, stops: stops}, direction)
       when is_map(stops) do
    stops_to_colors(stops, direction)
  end

  # A theme uses its primary scale's stops.
  defp resolve_palette(%{__struct__: Color.Palette.Theme, primary: %{stops: stops}}, direction)
       when is_map(stops) do
    stops_to_colors(stops, direction)
  end

  defp resolve_palette(_other, _direction) do
    []
  end

  defp valid_colors([color | rest]) do
    hex = normalise_color(color)

    if is_nil(hex) do
      valid_colors(rest)
    else
      [hex | valid_colors(rest)]
    end
  end

  defp valid_colors(_end_of_list) do
    []
  end

  # Tonal stops are typically `[50, 100, ..., 950]` — light to dark.
  # Sort numeric stops ascending; `:descending` reverses so the first
  # palette entry corresponds to the darkest stop.
  defp stops_to_colors(stops, direction) do
    sorted =
      stops
      |> Enum.sort_by(fn {label, _color} -> label end)
      |> Enum.map(fn {_label, color} -> color end)
      |> valid_colors()

    case direction do
      :ascending -> sorted
      :descending -> Enum.reverse(sorted)
    end
  end

  # Convert any colour input to a hex string, or `nil` when it is not a
  # colour. Hex strings pass through unchanged, once checked, since they
  # are written into an attribute; that is the only form accepted
  # without the optional `:color` dependency.
  defp normalise_color(nil) do
    nil
  end

  defp normalise_color(color) do
    if is_binary(color) and Regex.match?(@hex_color, color) do
      color
    else
      color_to_hex(color, Code.ensure_loaded?(Color))
    end
  end

  defp color_to_hex(color, true) do
    case to_srgb(color) do
      {:ok, srgb} -> Color.SRGB.to_hex(srgb)
      {:error, _reason} -> nil
    end
  end

  defp color_to_hex(_color, false) do
    nil
  end

  defp to_srgb(color) do
    with {:ok, source} <- Color.new(color) do
      Color.convert(source, Color.SRGB)
    end
  end

  # ---- per-term colour assignment -------------------------------------

  defp assign_colors(placements, [], _strategy, default_fill) do
    Enum.map(placements, fn p -> {p, default_fill} end)
  end

  defp assign_colors(placements, palette, :by_weight, _default_fill) do
    n = length(palette)

    placements
    |> Enum.with_index()
    |> Enum.sort_by(fn {p, _i} -> -p.weight end)
    |> Enum.with_index()
    |> Enum.map(fn {{p, original_index}, sorted_index} ->
      {p, original_index, Enum.at(palette, min(sorted_index, n - 1))}
    end)
    |> Enum.sort_by(fn {_p, original_index, _c} -> original_index end)
    |> Enum.map(fn {p, _i, color} -> {p, color} end)
  end

  defp assign_colors(placements, palette, :by_index, _default_fill) do
    n = length(palette)

    placements
    |> Enum.with_index()
    |> Enum.map(fn {p, i} -> {p, Enum.at(palette, rem(i, n))} end)
  end

  defp assign_colors(placements, palette, :by_hash, _default_fill) do
    n = length(palette)

    Enum.map(placements, fn p ->
      {p, Enum.at(palette, :erlang.phash2(p.term, n))}
    end)
  end

  # ---- SVG fragment generation ---------------------------------------

  defp background_rect(nil, _width, _height) do
    ""
  end

  defp background_rect(fill, width, height) do
    [~s|<rect width="#{width}" height="#{height}" fill="|, fill, ~s|"/>\n|]
  end

  defp render_text({placement, color}, font_family, font_weight) do
    %{term: term, x: x, y: y, font_size: font_size, rotation: rotation} = placement

    transform =
      if rotation == 0 do
        ""
      else
        ~s| transform="rotate(#{rotation} #{x} #{y})"|
      end

    [
      ~s|<text x="|,
      to_string(x),
      ~s|" y="|,
      to_string(y),
      ~s|" font-size="|,
      to_string(font_size),
      ~s|" font-family="|,
      escape(font_family),
      ~s|" font-weight="|,
      escape(font_weight),
      ~s|" fill="|,
      color,
      ~s|" text-anchor="middle" dominant-baseline="middle"|,
      transform,
      ~s|>|,
      escape(term),
      ~s|</text>\n|
    ]
  end

  # XML-escape five reserved characters. The colour and font-family
  # values come from controlled sources so we don't double-escape them
  # — but `term` is user content that may contain `<`, `>`, `&`.
  defp escape(text) when is_binary(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&apos;")
  end
end
