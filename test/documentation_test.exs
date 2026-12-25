defmodule Text.DocumentationTest do
  use ExUnit.Case, async: true

  # Runs the `iex>` examples of the README and the guides.
  doctest_file("README.md")
  doctest_file("guides/kwic.md")
  doctest_file("guides/line_wrapping.md")
  doctest_file("guides/sentiment.md")
  doctest_file("guides/text_classification.md", tags: [:requires_lid_176])

  if Code.ensure_loaded?(Bumblebee) do
    doctest_file("guides/pos_ner.md", tags: [:requires_bumblebee_model])
  end
end
