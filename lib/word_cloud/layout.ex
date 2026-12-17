defmodule Text.WordCloud.Layout do
  @moduledoc """
  Wordle-style spiral layout for word-cloud rendering.

  Takes a list of weighted terms (the output of `Text.WordCloud.terms/2`)
  and produces a list of placements — `(x, y, width, height, font_size,
  rotation)` tuples — that can be handed to any rendering surface (SVG,
  Canvas, PDF, …). The layout itself is renderer-agnostic: this module
  produces no markup.

  ### Algorithm

  Higher-weight terms are placed first, starting at the canvas centre.
  Each subsequent term sweeps outward along an Archimedean spiral; at
  each sample point, the candidate bounding box is tested against
  every previously-placed box. The first non-colliding position wins.
  Terms that find no fit within the canvas bounds are dropped from
  the output.

  This is the same recipe Jonathan Feinberg used in the original
  Wordle implementation (and that d3-cloud follows in the browser).
  Pure-BEAM bounding-box collision detection scales fine for the
  typical 100–300-term clouds; for larger inputs an occupancy-grid
  refinement would be the natural follow-up.

  ### Font metrics

  Word width and height depend on the rendering font. We can't measure
  that from inside Elixir without a font-rendering library, so the
  default metric callback uses a coarse monospace approximation
  (character width ≈ 0.6 × font size; height ≈ 1.2 × font size). For
  pixel-accurate layout, pass a `:font_metrics` callback that consults
  your real font (e.g. via Cairo, FreeType, or the browser's Canvas
  TextMetrics API in the consumer's runtime).

  """

  @typedoc "A placement map ready for rendering."
  @type placement :: %{
          term: String.t(),
          weight: float(),
          count: pos_integer(),
          kind: :word | :phrase,
          x: float(),
          y: float(),
          width: float(),
          height: float(),
          font_size: float(),
          rotation: number()
        }

  @typedoc "Term entries as returned by `Text.WordCloud.terms/2`."
  @type term_entry :: %{
          required(:term) => String.t(),
          required(:weight) => float(),
          required(:count) => pos_integer(),
          required(:kind) => :word | :phrase,
          optional(any()) => any()
        }

  # The most spiral positions tried for one term, so that a tiny
  # `:spiral_step` or a huge canvas cannot stall the layout.
  @max_spiral_samples 100_000

  @typedoc "Width/height pixel metrics for a term at a given font size."
  @type metrics :: {width :: number(), height :: number()}

  @doc """
  Lays out a list of weighted terms onto a `width × height` canvas.

  ### Arguments

  * `terms` — the output of `Text.WordCloud.terms/2` (or any list of
    `%{term, weight, count, kind}` maps).

  ### Options

  * `:width` — canvas width in pixels. Default `800`.

  * `:height` — canvas height in pixels. Default `600`.

  * `:font_size_range` — `{min, max}` font size, in pixels. The top
    weight (`1.0`) maps to the max; weight `0.0` maps to the min.
    Default `{12, 96}`.

  * `:rotations` — list of rotation angles (degrees) to choose from
    per term, or one of the atoms `:radial` or `:spiral`. Default `[0]`
    (horizontal only). Common list alternatives are `[0, 90]` or
    `[-30, 0, 30]`.

    * `:radial` orients each word along the angle from canvas centre
      to its placement (sunburst style — words point outward like
      spokes).

    * `:spiral` orients each word **tangent** to the radial spoke
      (vortex style — words flow around concentric arcs, the way the
      eye reads a logarithmic-spiral logo).

    Both modes clamp final rotations to `[-90°, 90°]` so words always
    read left-to-right rather than upside-down.

  * `:padding` — pixel padding added to every bounding box for
    collision testing. Default `2`.

  * `:font_metrics` — `(term, font_size) -> {width, height}`
    callback. Default uses a monospace approximation (character
    width = `0.6 × font_size`, height = `1.2 × font_size`).

  * `:spiral_step` — angular increment of the Archimedean spiral
    sampling. Smaller = more thorough but slower. Default `0.1`.

  * `:max_spiral_radius` — cap on spiral radius (pixels) before
    declaring "no fit". Default `max(width, height)`.

  At most #{@max_spiral_samples} positions are tried for each term: when
  `:spiral_step` is smaller than the spiral radius divided by that, the
  step is widened to it. Unknown options, and options with an invalid
  value, are ignored and the default applies; a `:font_metrics`
  callback that does not return two non-negative numbers gets the
  default metrics for that term.

  ### Returns

  * A list of placement maps with `x`, `y`, `width`, `height`,
    `font_size`, and `rotation` filled in. Sorted in placement order
    (highest weight first). Terms that did not fit are omitted, as are
    entries that are not term maps with a valid string `:term` and a
    `:weight` in `0.0..1.0`. `[]` when `terms` is not a list.

  ### Examples

      iex> terms = [%{term: "hello", weight: 1.0, count: 5, kind: :word}]
      iex> [p] = Text.WordCloud.Layout.layout(terms, width: 800, height: 600)
      iex> p.term
      "hello"
      iex> p.font_size > 0
      true

  """
  @spec layout([term_entry()], keyword()) :: [placement()]
  def layout(terms, options \\ []) do
    options = Text.Options.keyword(options)
    width = Text.Options.get(options, :width, 800, &positive_number?/1)
    height = Text.Options.get(options, :height, 600, &positive_number?/1)
    {min_fs, max_fs} = Text.Options.get(options, :font_size_range, {12, 96}, &font_size_range?/1)
    rotations = Text.Options.get(options, :rotations, [0], &rotations?/1)
    padding = Text.Options.get(options, :padding, 2, &non_negative_number?/1)
    metrics = Text.Options.get(options, :font_metrics, &default_metrics/2, &is_function(&1, 2))
    spiral_step = Text.Options.get(options, :spiral_step, 0.1, &positive_number?/1)

    max_radius =
      Text.Options.get(options, :max_spiral_radius, max(width, height), &positive_number?/1)

    centre_x = width / 2
    centre_y = height / 2

    sorted =
      terms
      |> Text.WordCloud.Tokens.term_entries()
      |> Enum.sort_by(&(-&1.weight))

    canvas = %{
      padding: padding,
      cx: centre_x,
      cy: centre_y,
      width: width,
      height: height,
      spiral_step: max(spiral_step, max_radius / @max_spiral_samples),
      max_radius: max_radius
    }

    {placed, _boxes} =
      Enum.reduce(sorted, {[], []}, fn term, {placed_acc, boxes_acc} ->
        font_size = font_size_for(term.weight, min_fs, max_fs)
        {raw_w, raw_h} = term_metrics(metrics, term.term, font_size)
        rotation_pick = build_rotation_picker(term, rotations)

        case find_position(raw_w, raw_h, boxes_acc, canvas, rotation_pick) do
          {:ok, x, y, rotation, bw, bh} ->
            placement = %{
              term: term.term,
              weight: term.weight,
              count: term.count,
              kind: term.kind,
              x: x,
              y: y,
              width: raw_w,
              height: raw_h,
              font_size: font_size,
              rotation: rotation
            }

            box = {x - (bw + padding) / 2, y - (bh + padding) / 2, bw + padding, bh + padding}
            {[placement | placed_acc], [box | boxes_acc]}

          :no_fit ->
            {placed_acc, boxes_acc}
        end
      end)

    Enum.reverse(placed)
  end

  defp positive_number?(value) do
    is_number(value) and value > 0
  end

  defp non_negative_number?(value) do
    is_number(value) and value >= 0
  end

  defp font_size_range?({min, max}) do
    non_negative_number?(min) and is_number(max) and max >= min
  end

  defp font_size_range?(_range) do
    false
  end

  defp rotations?(rotations) when rotations in [:radial, :spiral] do
    true
  end

  defp rotations?([_ | _] = rotations) do
    Enum.all?(rotations, &is_number/1)
  end

  defp rotations?(_rotations) do
    false
  end

  defp term_metrics(metrics, term, font_size) do
    case metrics.(term, font_size) do
      {width, height} = size
      when is_number(width) and is_number(height) and width >= 0 and height >= 0 ->
        size

      _other ->
        default_metrics(term, font_size)
    end
  end

  # ---- font sizing -----------------------------------------------------

  defp font_size_for(weight, min_fs, max_fs) when weight >= 0.0 and weight <= 1.0 do
    min_fs + weight * (max_fs - min_fs)
  end

  # Returns a `(theta, x, y, cx, cy) -> rotation` callback. For a fixed
  # rotation list, the rotation is picked deterministically by hashing
  # the term and ignores the position. For `:radial` mode, the rotation
  # tracks the angle from canvas centre to the spiral position, clamped
  # to `[-90°, 90°]` so words always read left-to-right.
  defp build_rotation_picker(_term, :radial) do
    fn _theta, x, y, cx, cy -> radial_rotation(x, y, cx, cy) end
  end

  defp build_rotation_picker(_term, :spiral) do
    fn _theta, x, y, cx, cy -> spiral_rotation(x, y, cx, cy) end
  end

  defp build_rotation_picker(_term, [single]) do
    fn _theta, _x, _y, _cx, _cy -> single end
  end

  defp build_rotation_picker(%{term: term}, rotations) when is_list(rotations) do
    index = :erlang.phash2(term, length(rotations))
    fixed = Enum.at(rotations, index)
    fn _theta, _x, _y, _cx, _cy -> fixed end
  end

  defp radial_rotation(x, y, cx, cy) do
    degrees = :math.atan2(y - cy, x - cx) * 180.0 / :math.pi()
    clamp_legible(degrees)
  end

  # Tangent-to-the-spoke orientation: 90° offset from the radial angle,
  # then legibility-clamped. At any non-trivial radius this approximates
  # the tangent of the underlying Archimedean spiral.
  defp spiral_rotation(x, y, cx, cy) do
    degrees = :math.atan2(y - cy, x - cx) * 180.0 / :math.pi() + 90.0

    degrees =
      if degrees > 180.0 do
        degrees - 360.0
      else
        degrees
      end

    clamp_legible(degrees)
  end

  # Words rotated past ±90° read upside-down. Reflect angles in those
  # ranges through 180° so every word still reads left-to-right while
  # preserving the radial alignment to within ±90° of the spoke.
  defp clamp_legible(degrees) when degrees > 90.0 do
    degrees - 180.0
  end

  defp clamp_legible(degrees) when degrees < -90.0 do
    degrees + 180.0
  end

  defp clamp_legible(degrees) do
    degrees
  end

  # ---- bounding box rotation -------------------------------------------

  # For axis-aligned collision testing, a rotated box is approximated by
  # its axis-aligned bounding box (AABB). For the common 0/±90/±30 cases
  # this is conservative but produces visually-pleasing layouts.
  defp rotated_box(w, h, 0) do
    {w, h}
  end

  defp rotated_box(w, h, 180) do
    {w, h}
  end

  defp rotated_box(w, h, 90) do
    {h, w}
  end

  defp rotated_box(w, h, -90) do
    {h, w}
  end

  defp rotated_box(w, h, 270) do
    {h, w}
  end

  defp rotated_box(w, h, degrees) do
    rad = degrees * :math.pi() / 180.0
    abs_cos = abs(:math.cos(rad))
    abs_sin = abs(:math.sin(rad))
    {w * abs_cos + h * abs_sin, w * abs_sin + h * abs_cos}
  end

  # ---- spiral search ---------------------------------------------------

  # Samples points along an Archimedean spiral r = a*θ, with `a` chosen
  # so the spiral expands at roughly 1 pixel per radian. The `rotation`
  # callback returns the rotation degrees to use at each candidate
  # position — fixed for hashed-list rotations, position-dependent for
  # `:radial` mode. The bounding box is recomputed per candidate so
  # radial mode's varying rotation produces correct collision tests.
  defp find_position(raw_w, raw_h, boxes, canvas, rotation_pick) do
    do_spiral(0.0, raw_w, raw_h, boxes, canvas, rotation_pick)
  end

  defp do_spiral(theta, _rw, _rh, _boxes, %{max_radius: max_r}, _pick) when theta > max_r do
    :no_fit
  end

  defp do_spiral(theta, raw_w, raw_h, boxes, canvas, rotation_pick) do
    %{cx: cx, cy: cy, padding: padding, spiral_step: step} = canvas
    r = theta
    x = cx + r * :math.cos(theta)
    y = cy + r * :math.sin(theta)
    rotation = rotation_pick.(theta, x, y, cx, cy)
    {bw, bh} = rotated_box(raw_w, raw_h, rotation)
    padded_w = bw + padding
    padded_h = bh + padding

    if within_canvas?(x, y, padded_w, padded_h, canvas.width, canvas.height) and
         not collides?(x, y, padded_w, padded_h, boxes) do
      {:ok, x, y, rotation, bw, bh}
    else
      do_spiral(theta + step, raw_w, raw_h, boxes, canvas, rotation_pick)
    end
  end

  defp within_canvas?(x, y, bw, bh, canvas_w, canvas_h) do
    x - bw / 2 >= 0 and x + bw / 2 <= canvas_w and
      y - bh / 2 >= 0 and y + bh / 2 <= canvas_h
  end

  # AABB intersection test: two boxes overlap iff each axis interval
  # overlaps. The `boxes` list stores `{top_left_x, top_left_y, w, h}`
  # tuples; the candidate `(x, y)` is its centre.
  defp collides?(x, y, bw, bh, boxes) do
    candidate_left = x - bw / 2
    candidate_right = x + bw / 2
    candidate_top = y - bh / 2
    candidate_bottom = y + bh / 2

    Enum.any?(boxes, fn {bx, by, ew, eh} ->
      not (candidate_right < bx or candidate_left > bx + ew or
             candidate_bottom < by or candidate_top > by + eh)
    end)
  end

  # ---- font metrics: monospace approximation --------------------------

  defp default_metrics(term, font_size) do
    char_width = font_size * 0.6
    char_height = font_size * 1.2
    width = String.length(term) * char_width
    {width, char_height}
  end
end
