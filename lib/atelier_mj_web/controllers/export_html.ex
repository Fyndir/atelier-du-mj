defmodule AtelierMjWeb.ExportHTML do
  use AtelierMjWeb, :html
  import AtelierMjWeb.PrintHTML, only: [card_group: 1]

  embed_templates "export_html/*"

  def inch(v), do: "#{:erlang.float_to_binary(v * 1.0, decimals: 4)}in"

  def page_rule({w, h}), do: "@page { size: #{inch(w)} #{inch(h)}; margin: 0; }"

  @doc "Morceaux de la map qui composent le plateau, recollés."
  attr :blocks, :list, required: true
  attr :map, :map, required: true

  def blocks(assigns) do
    ~H"""
    <div
      :for={b <- @blocks}
      class="block"
      style={"left: #{inch(b.left)}; top: #{inch(b.top)}; width: #{inch(b.width)}; height: #{inch(b.height)};"}
    >
      <img
        src={AtelierMjWeb.ImageURL.map_src(@map)}
        style={"left: #{inch(b.src_left)}; top: #{inch(b.src_top)};"}
        alt=""
      />
    </div>
    """
  end
end
