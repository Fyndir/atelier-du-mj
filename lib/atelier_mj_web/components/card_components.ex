defmodule AtelierMjWeb.CardComponents do
  @moduledoc """
  Rendu d'une carte D&D (monstre, sort, objet). Chaque élément marqué
  `data-block` peut passer sur une carte suivante quand le texte ne tient pas :
  la mise en page finale (taille de police, découpage) est faite par
  `CardLayout` dans `priv/static/js/app.js`.
  """
  use Phoenix.Component

  alias AtelierMj.Cards.Entry

  @formats %{
    "poker" => %{label: "Poker 63 × 88 mm", w: 63, h: 88},
    "tarot" => %{label: "Tarot 70 × 120 mm", w: 70, h: 120},
    "a6" => %{label: "A6 105 × 148 mm", w: 105, h: 148},
    # Petite carte (aide du MJ).
    "mini" => %{label: "Mini 44 × 63 mm", w: 44, h: 63}
  }

  def formats, do: @formats
  def format_keys, do: ~w(poker tarot a6)
  def format_options, do: Enum.map(format_keys(), &{@formats[&1].label, &1})
  @doc "Format des cartes à l'impression, sauf choix contraire."
  def default_format, do: "a6"
  def format(key), do: Map.get(@formats, key, @formats[default_format()])

  @doc """
  Page (en pouces) qui place le plus de cartes du format : portrait, ou paysage
  s'il en tient davantage (deux A6 sur une A4 en paysage, une seule en portrait).
  Même calcul que la mise en page des cartes (marges de 6 mm).
  """
  def card_page(paper, fmt) do
    fit = fn len_in, card_mm -> max(1, floor((len_in * 25.4 - 12) / card_mm)) end
    count = fn {w, h} -> fit.(w, fmt.w) * fit.(h, fmt.h) end
    portrait = AtelierMj.Printing.Paper.dimensions(paper, "portrait")
    landscape = AtelierMj.Printing.Paper.dimensions(paper, "landscape")
    if count.(landscape) > count.(portrait), do: landscape, else: portrait
  end

  @ability_labels [
    {"for", "FOR"},
    {"dex", "DEX"},
    {"con", "CON"},
    {"int", "INT"},
    {"sag", "SAG"},
    {"cha", "CHA"}
  ]

  # Valeurs en gros sous le nom.
  @tiles [{"ac", "CA"}, {"hp", "PV"}, {"speed", "Vitesse"}, {"initiative", "Initiative"}]

  @monster_lines [
    {"skills", "Compétences"},
    {"vulnerabilities", "Vulnérabilités"},
    {"resistances", "Résistances"},
    {"immunities", "Immunités"},
    {"gear", "Équipement"},
    {"senses", "Sens"},
    {"languages", "Langues"}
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
    d = assigns.card.data || %{}
    stat_block? = AtelierMj.Cards.Card.stat_block?(assigns.card.kind)
    {cr, _} = if stat_block?, do: Entry.split_cr(d["cr"]), else: {nil, nil}
    assigns = assign(assigns, d: d, cr: cr)

    ~H"""
    <article
      id={@id}
      class={["dnd-card", "dnd-card-#{@card.kind}"]}
      data-card-source
      data-card-id={@card.id}
      data-name={@card.name}
    >
      <header class="dc-head">
        <div class="dc-title">
          <h3 class="dc-name">{@card.name}</h3>
          <span :if={@cr} class="dc-cr">FP {@cr}</span>
        </div>
        <p :if={present?(@d["meta"])} class="dc-meta">{@d["meta"]}</p>
      </header>
      <div class="dc-body">
        <%= case @card.kind do %>
          <% kind when kind in ["monster", "npc", "minor_npc", "player"] -> %>
            <.monster d={@d} />
          <% "spell" -> %>
            <.spell d={@d} />
          <% "table" -> %>
            <.ref_table text={@d["text"]} />
          <% _ -> %>
            <img :if={@d["map_src"]} src={@d["map_src"]} alt="" class="dc-gm-map" data-block />
            <.paragraphs text={@d["text"]} />
        <% end %>
      </div>
      <footer class="dc-foot">
        <span class="dc-source">
          <b :if={present?(@d["place"])} class="dc-place">{@d["place"]}</b> {@d["source"]}
        </span>
        <span class="dc-page"></span>
      </footer>
    </article>
    """
  end

  attr :card, :map, required: true
  attr :id, :string, default: nil
  attr :width, :any, default: nil, doc: "largeur en mm (aperçu)"
  attr :height, :any, default: nil, doc: "hauteur en mm (aperçu)"

  @doc """
  Dos de carte : l'illustration de la carte si elle existe (et que le dos
  uniforme n'est pas demandé), sinon un dos générique (cadre ornementé et
  emblème) qui indique le type de carte.
  """
  def card_back(assigns) do
    assigns =
      assign(assigns,
        src:
          if(!Map.get(assigns.card, :plain_back),
            do: AtelierMjWeb.ImageURL.card_image_src(assigns.card)
          ),
        style: if(assigns.width, do: "width: #{assigns.width}mm; height: #{assigns.height}mm;")
      )

    ~H"""
    <article
      id={@id}
      class={["dnd-card", "dc-back", "dnd-card-#{@card.kind}", @src && "dc-back-has-art"]}
      data-card-back={@card.id}
      data-back-kind={if @src, do: "art", else: @card.kind}
      style={@style}
    >
      <%= if @src do %>
        <div class="dc-back-art">
          <img
            src={@src}
            alt={@card.name}
            class={"fit-#{@card.image_fit || "cover"}"}
            style={AtelierMjWeb.ImageURL.focus_style(@card)}
          />
          <p :if={@card.image_credit} class="dc-back-credit">{@card.image_credit}</p>
        </div>
      <% else %>
        <div class="dc-back-frame">
          <span class="dc-corner dc-corner-tl"></span>
          <span class="dc-corner dc-corner-tr"></span>
          <span class="dc-corner dc-corner-bl"></span>
          <span class="dc-corner dc-corner-br"></span>
          <.emblem :if={!@card.data["number"]} kind={@card.kind} />
          <p :if={@card.data["number"]} class="dc-back-number">{@card.data["number"]}</p>
          <p :if={@card.data["dungeon"] not in [nil, ""]} class="dc-back-dungeon">
            {@card.data["dungeon"]}
          </p>
          <p :if={@card.data["map"] not in [nil, ""]} class="dc-back-map">{@card.data["map"]}</p>
          <p class="dc-back-label">{AtelierMj.Cards.Card.kind_label(@card.kind)}</p>
        </div>
      <% end %>
    </article>
    """
  end

  attr :kind, :string, required: true

  # Emblèmes originaux, dessinés pour l'application.
  defp emblem(%{kind: "monster"} = assigns) do
    ~H"""
    <svg class="dc-emblem" viewBox="0 0 100 100" aria-hidden="true">
      <circle cx="50" cy="50" r="40" class="ring" />
      <circle cx="50" cy="50" r="34" class="ring thin" />
      <path d="M30 22 Q52 46 38 82 Q44 50 30 22Z" />
      <path d="M45 19 Q67 45 53 84 Q59 49 45 19Z" />
      <path d="M60 22 Q80 46 67 81 Q72 50 60 22Z" />
    </svg>
    """
  end

  defp emblem(%{kind: kind} = assigns) when kind in ["npc", "minor_npc", "player"] do
    ~H"""
    <svg class="dc-emblem" viewBox="0 0 100 100" aria-hidden="true">
      <circle cx="50" cy="50" r="40" class="ring" />
      <circle cx="50" cy="50" r="34" class="ring thin" />
      <path d="M50 20 Q66 22 68 42 Q68 54 60 58 L40 58 Q32 54 32 42 Q34 22 50 20Z" />
      <circle cx="50" cy="42" r="9" class="hole" />
      <path d="M26 80 Q28 62 50 60 Q72 62 74 80Z" />
    </svg>
    """
  end

  defp emblem(%{kind: "spell"} = assigns) do
    ~H"""
    <svg class="dc-emblem" viewBox="0 0 100 100" aria-hidden="true">
      <circle cx="50" cy="50" r="40" class="ring" />
      <circle cx="50" cy="50" r="34" class="ring thin" />
      <polygon points="50,18 56,40 78,32 62,50 78,68 56,60 50,82 44,60 22,68 38,50 22,32 44,40" />
      <circle cx="50" cy="50" r="6" class="hole" />
      <circle
        :for={a <- 0..7}
        cx={50 + 37 * :math.cos(a * :math.pi() / 4 + 0.39)}
        cy={50 + 37 * :math.sin(a * :math.pi() / 4 + 0.39)}
        r="1.6"
      />
    </svg>
    """
  end

  defp emblem(%{kind: "gm"} = assigns) do
    ~H"""
    <svg class="dc-emblem" viewBox="0 0 100 100" aria-hidden="true">
      <circle cx="50" cy="50" r="40" class="ring" />
      <circle cx="50" cy="50" r="34" class="ring thin" />
      <path d="M30 30 H70 V74 H30Z M36 40 H64 M36 50 H64 M36 60 H56" class="facet-ink" />
    </svg>
    """
  end

  defp emblem(assigns) do
    ~H"""
    <svg class="dc-emblem" viewBox="0 0 100 100" aria-hidden="true">
      <circle cx="50" cy="50" r="40" class="ring" />
      <circle cx="50" cy="50" r="34" class="ring thin" />
      <path d="M50 22 L72 38 L50 80 L28 38Z" />
      <path d="M28 38 L72 38 M39 38 L50 22 L61 38 M39 38 L50 80 L61 38" class="facet" />
    </svg>
    """
  end

  attr :d, :map, required: true

  defp monster(assigns) do
    d = assigns.d

    tiles =
      for {key, label} <- @tiles, present?(d[key]) do
        {main, detail} = Entry.split_value(d[key])
        %{label: label, main: main, detail: detail}
      end

    # Le FP est dans le bandeau ; ses points d'expérience restent sur la carte.
    {cr, cr_detail} = Entry.split_cr(d["cr"])

    assigns =
      assign(assigns,
        tiles: tiles,
        abilities: @ability_labels,
        saves?: Enum.any?(@ability_labels, fn {key, _} -> own_save(d, key) != nil end),
        lines: Enum.filter(@monster_lines, fn {k, _} -> present?(d[k]) end),
        cr: cr,
        cr_detail: cr_detail
      )

    ~H"""
    <div :if={@tiles != []} class="dc-tiles" data-block>
      <div :for={t <- @tiles} class="dc-tile">
        <span class="dc-tile-label">{t.label}</span>
        <strong :if={t.main}>{t.main}</strong>
        <small :if={present?(t.detail)}>{t.detail}</small>
      </div>
    </div>
    <table :if={has_abilities?(@d)} class="dc-abilities" data-block>
      <tr>
        <th :for={{_, label} <- @abilities}>{label}</th>
      </tr>
      <tr class="dc-mods">
        <td :for={{key, _} <- @abilities}>{ability(@d, key, "mod")}</td>
      </tr>
      <tr class="dc-scores">
        <td :for={{key, _} <- @abilities}>{ability(@d, key, "score")}</td>
      </tr>
      <tr :if={@saves?} class="dc-saves">
        <td :for={{key, _} <- @abilities}>
          <span :if={own_save(@d, key)}>JdS {own_save(@d, key)}</span>
        </td>
      </tr>
    </table>
    <p :for={{key, label} <- @lines} class="dc-line" data-block>
      <b>{label}</b> {@d[key]}
    </p>
    <p :if={present?(@cr_detail)} class="dc-line dc-xp" data-block>
      <b :if={is_nil(@cr)}>FP</b> {@cr_detail}
    </p>
    <%= for section <- @d["sections"] || [] do %>
      <h4 :if={present?(section["title"])} class="dc-section" data-block data-keep-next>
        {section["title"]}
      </h4>
      <.entry :for={entry <- entries(section["text"])} entry={entry} />
    <% end %>
    """
  end

  attr :entry, :map, required: true

  # Une entrée : nom, limite d'usage (« recharge 5–6 »), en-tête d'attaque, texte.
  defp entry(assigns) do
    {name, limit} = Entry.split_name(assigns.entry.name)
    parsed = Entry.parse(assigns.entry.text)
    assigns = assign(assigns, name: name, limit: limit, parsed: parsed)

    ~H"""
    <p class={["dc-entry", @parsed.type != :text && "dc-attack"]} data-block phx-no-format><b :if={@name} class="dc-entry-name">{@name}{if @parsed.type == :text and is_nil(@limit), do: "."}</b> <span :if={@limit} class="dc-limit">{@limit}</span> <span :if={@parsed.chips != []} class="dc-chips"><%= for {chip, i} <- Enum.with_index(@parsed.chips) do %><span class={i == 0 && "dc-hit"}>{chip}</span> <% end %></span><.rich text={@parsed.text} /></p>
    """
  end

  attr :text, :string, required: true

  # Sur une seule ligne : un retour à la ligne du modèle ajouterait une espace
  # avant la ponctuation (« DD 9 ) »).
  defp rich(assigns) do
    ~H"""
    <span class="dc-rich" phx-no-format><%= for {type, part} <- Entry.segments(@text) do %><%= if type == :text do %>{part}<% else %><b class={"dc-#{type}"}>{part}</b><% end %><% end %></span>
    """
  end

  # Jet de sauvegarde, seulement s'il diffère du modificateur.
  defp own_save(d, key) do
    save = ability(d, key, "save")
    if present?(save) and sign(save) != sign(ability(d, key, "mod")), do: save
  end

  defp sign(v),
    do: v |> to_string() |> String.replace(~r/[−–]/u, "-") |> String.replace(~r/\s/, "")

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

  # Tableau de référence : lignes « D20 | Effets », une table par ligne (la carte se
  # découpe en pages ligne par ligne) aux colonnes de même largeur ; la première
  # ligne est l'en-tête. Une ligne sans « | » reste un paragraphe.
  attr :text, :string, default: ""

  defp ref_table(assigns) do
    {table_rows, ncol} = AtelierMj.Cards.RefTable.rows(assigns.text)
    widths = AtelierMj.Cards.RefTable.widths(table_rows, ncol)
    rows = Enum.map(table_rows, &if(ncol == 0, do: {:para, Enum.join(&1, " ")}, else: {:row, &1}))
    first_row = if ncol > 0, do: 0

    assigns =
      assign(assigns,
        rows: Enum.with_index(rows),
        widths: widths,
        ncol: ncol,
        first_row: first_row
      )

    ~H"""
    <%= for {row, k} <- @rows do %>
      <%= case row do %>
        <% {:para, text} -> %>
          <p class="dc-text" data-block>{text}</p>
        <% {:row, cells} -> %>
          <table class={["dc-ref", k == @first_row && "dc-ref-head"]} data-block>
            <colgroup><col :for={w <- @widths} style={"width: #{w}%"} /></colgroup>
            <tr>
              <td :for={i <- 0..(@ncol - 1)//1}>{Enum.at(cells, i) || ""}</td>
            </tr>
          </table>
      <% end %>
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

  @doc "Cartes d'impression (non enregistrées) des points d'intérêt d'un donjon."
  def event_cards(dungeon, events) do
    # Au dos, le nom de la map (niveau) avec le numéro : on sait où chercher.
    level_names =
      case dungeon.levels do
        %Ecto.Association.NotLoaded{} -> %{}
        levels -> Map.new(levels, &{&1.id, &1.name})
      end

    for e <- events do
      %AtelierMj.Cards.Card{
        id: "event-#{e.id}",
        kind: "event",
        name: "#{e.number}. #{e.title}",
        data: %{
          "meta" => e.trigger || "",
          "text" => e.text || "",
          "source" => dungeon.name,
          "number" => e.number,
          "dungeon" => dungeon.name,
          "map" => level_label(level_names[e.level_id], dungeon.name)
        }
      }
    end
  end

  # Nom du niveau au dos, sans répéter le donjon (« Praxys, la tour de Sydon —
  # niveau 2 » → « niveau 2 » ; un niveau qui porte le nom du donjon → rien).
  defp level_label(nil, _dungeon), do: nil

  defp level_label(level, dungeon) do
    case String.trim_leading(level, dungeon) do
      ^level ->
        level

      rest ->
        rest
        |> String.replace(~r/^\s*[—–-]\s*/u, "")
        |> String.trim()
        |> then(&if(&1 == "", do: nil, else: &1))
    end
  end

  @doc """
  Cartes d'aide du MJ : une par niveau qui a des points d'intérêt, avec sa map en
  petit (les marqueurs 1, 2… y montrent où chaque point d'intérêt se déclenche) puis
  la liste des points d'intérêt. Les points d'intérêt sans niveau ont une carte sans map.
  """
  def gm_cards(dungeon, events) do
    levels =
      case dungeon.levels do
        %Ecto.Association.NotLoaded{} -> []
        levels -> levels
      end

    by_level = Enum.group_by(events, & &1.level_id)
    with_level = for l <- levels, evs = by_level[l.id], evs != nil, do: {l, evs}
    known = MapSet.new(with_level, fn {l, _} -> l.id end)
    rest = Enum.reject(events, &MapSet.member?(known, &1.level_id))

    cards =
      Enum.map(with_level, fn {level, evs} ->
        map = if match?(%AtelierMj.Maps.DungeonMap{}, level.map), do: level.map
        gm_card(dungeon, evs, "gm-#{dungeon.id}-#{level.id}", level.name, map)
      end)

    cards ++ if(rest == [], do: [], else: [gm_card(dungeon, rest, "gm-#{dungeon.id}", nil, nil)])
  end

  defp gm_card(dungeon, events, id, level_name, map) do
    %AtelierMj.Cards.Card{
      id: id,
      kind: "gm",
      name: level_name || "Points d'intérêt",
      data: %{
        "meta" => dungeon.name,
        "map_src" => map && AtelierMjWeb.ImageURL.map_src(map),
        # Feuille d'aide du MJ : papier de la map, orientée comme elle.
        "paper" => map && map.paper,
        "orientation" =>
          map && if(map.width_px > map.height_px, do: "landscape", else: "portrait"),
        "text" =>
          Enum.map_join(events, "\n", fn e ->
            # Sur la map, le lieu (« O1. Geysers… ») suffit : son code est le marqueur.
            if(map, do: e.title, else: "#{e.number}. #{e.title}") <>
              if(e.trigger not in [nil, ""] and is_nil(map), do: " — #{e.trigger}", else: "")
          end),
        "source" => "Aide du MJ"
      }
    }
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
