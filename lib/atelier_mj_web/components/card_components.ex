defmodule AtelierMjWeb.CardComponents do
  @moduledoc """
  Rendu d'une carte D&D (monstre, sort, objet). Chaque élément marqué
  `data-block` peut passer sur une carte suivante quand le texte ne tient pas :
  la mise en page finale (taille de police, découpage) est faite par
  `CardLayout` dans `priv/static/js/app.js`.
  """
  use Phoenix.Component

  @formats %{
    "poker" => %{label: "Poker 63 × 88 mm", w: 63, h: 88},
    "tarot" => %{label: "Tarot 70 × 120 mm", w: 70, h: 120},
    "a6" => %{label: "A6 105 × 148 mm", w: 105, h: 148}
  }

  def formats, do: @formats
  def format_keys, do: ~w(poker tarot a6)
  def format_options, do: Enum.map(format_keys(), &{@formats[&1].label, &1})
  def format(key), do: Map.get(@formats, key, @formats["poker"])

  # 3 lignes de 2 caractéristiques, comme dans les livres 2024.
  @ability_labels [
    [{"for", "FOR"}, {"int", "INT"}],
    [{"dex", "DEX"}, {"sag", "SAG"}],
    [{"con", "CON"}, {"cha", "CHA"}]
  ]

  @monster_lines [
    {"skills", "Compétences"},
    {"vulnerabilities", "Vulnérabilités"},
    {"resistances", "Résistances"},
    {"immunities", "Immunités"},
    {"gear", "Équipement"},
    {"senses", "Sens"},
    {"languages", "Langues"},
    {"cr", "FP"}
  ]

  @spell_lines [
    {"casting_time", "Temps d'incantation"},
    {"range", "Portée"},
    {"components", "Composantes"},
    {"duration", "Durée"}
  ]

  attr :card, :map, required: true
  attr :id, :string, default: nil

  @doc "Source (non découpée) d'une carte ; `CardLayout` en tire les cartes finales."
  def card_source(assigns) do
    assigns = assign(assigns, :d, assigns.card.data || %{})

    ~H"""
    <article
      id={@id}
      class={["dnd-card", "dnd-card-#{@card.kind}"]}
      data-card-source
      data-name={@card.name}
    >
      <header class="dc-head">
        <h3 class="dc-name">{@card.name}</h3>
        <p :if={present?(@d["meta"])} class="dc-meta">{@d["meta"]}</p>
      </header>
      <div class="dc-body">
        <%= case @card.kind do %>
          <% "monster" -> %>
            <.monster d={@d} />
          <% "spell" -> %>
            <.spell d={@d} />
          <% _ -> %>
            <.paragraphs text={@d["text"]} />
        <% end %>
      </div>
      <footer class="dc-foot">
        <span class="dc-source">{@d["source"]}</span>
        <span class="dc-page"></span>
      </footer>
    </article>
    """
  end

  attr :d, :map, required: true

  defp monster(assigns) do
    assigns =
      assigns
      |> assign(:abilities, @ability_labels)
      |> assign(:lines, Enum.filter(@monster_lines, fn {k, _} -> present?(assigns.d[k]) end))

    ~H"""
    <div class="dc-core" data-block>
      <span :if={present?(@d["ac"])}><b>CA</b> {@d["ac"]}</span>
      <span :if={present?(@d["initiative"])}><b>Initiative</b> {@d["initiative"]}</span>
      <span :if={present?(@d["hp"])}><b>PV</b> {@d["hp"]}</span>
      <span :if={present?(@d["speed"])} class="dc-wide"><b>Vitesse</b> {@d["speed"]}</span>
    </div>
    <table :if={has_abilities?(@d)} class="dc-abilities" data-block>
      <tr>
        <th></th>
        <th>Val.</th>
        <th>Mod</th>
        <th>JdS</th>
        <th></th>
        <th>Val.</th>
        <th>Mod</th>
        <th>JdS</th>
      </tr>
      <tr :for={pair <- @abilities}>
        <%= for {key, label} <- pair do %>
          <th>{label}</th>
          <td>{ability(@d, key, "score")}</td>
          <td>{ability(@d, key, "mod")}</td>
          <td>{ability(@d, key, "save")}</td>
        <% end %>
      </tr>
    </table>
    <p :for={{key, label} <- @lines} class="dc-line" data-block>
      <b>{label}</b> {@d[key]}
    </p>
    <%= for section <- @d["sections"] || [] do %>
      <h4 :if={present?(section["title"])} class="dc-section" data-block data-keep-next>
        {section["title"]}
      </h4>
      <p :for={entry <- entries(section["text"])} class="dc-entry" data-block>
        <b :if={entry.name}><i>{entry.name}.</i></b> {entry.text}
      </p>
    <% end %>
    """
  end

  attr :d, :map, required: true

  defp spell(assigns) do
    assigns =
      assign(assigns, :lines, Enum.filter(@spell_lines, fn {k, _} -> present?(assigns.d[k]) end))

    ~H"""
    <div :if={@lines != []} class="dc-spell-lines" data-block>
      <p :for={{key, label} <- @lines} class="dc-line"><b>{label}</b> {@d[key]}</p>
    </div>
    <.paragraphs text={@d["text"]} />
    <%= if present?(@d["higher_levels"]) do %>
      <.paragraphs text={@d["higher_levels"]} class="dc-higher" />
    <% end %>
    """
  end

  attr :text, :string, default: ""
  attr :class, :string, default: nil

  defp paragraphs(assigns) do
    ~H"""
    <p :for={para <- split_paragraphs(@text)} class={["dc-text", @class]} data-block>{para}</p>
    """
  end

  defp ability(d, key, field), do: get_in(d, ["abilities", key, field]) || ""

  defp has_abilities?(d) do
    Enum.any?(d["abilities"] || %{}, fn {_k, v} -> present?(v["score"]) end)
  end

  defp present?(v), do: is_binary(v) and String.trim(v) != ""

  defp split_paragraphs(text) do
    (text || "") |> String.split(~r/\n+/u) |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
  end

  @doc "Entrées d'une section : « Nom. Texte » par ligne."
  def entries(text) do
    for line <- split_paragraphs(text) do
      case Regex.run(~r/^([^.]{1,70}?(?:\([^)]*\))?)\.\s+(.+)$/su, line) do
        [_, name, rest] when byte_size(name) < 80 -> %{name: name, text: rest}
        _ -> %{name: nil, text: line}
      end
    end
  end
end
