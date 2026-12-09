defmodule AtelierMjWeb.ExportHTML do
  use AtelierMjWeb, :html
  import AtelierMjWeb.PrintHTML, only: [card_group: 1]

  embed_templates "export_html/*"

  def inch(v), do: "#{:erlang.float_to_binary(v * 1.0, decimals: 4)}in"

  def page_rule({w, h}), do: "@page { size: #{inch(w)} #{inch(h)}; margin: 0; }"
end
