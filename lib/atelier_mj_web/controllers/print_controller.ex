defmodule AtelierMjWeb.PrintController do
  @moduledoc """
  Pages d'impression : une page HTML par feuille, dimensionnée en pouces
  (`@page` CSS). À imprimer à l'échelle 100 %, sans marges du navigateur.
  """
  use AtelierMjWeb, :controller
  require Logger

  alias AtelierMj.{Cards, Maps, Tokens}
  alias AtelierMj.Printing.Paper
  alias AtelierMjWeb.CardComponents

  def map(conn, %{"id" => id} = params) do
    user = conn.assigns.current_user

    with %{} = map <- Maps.get_map(user, id),
         {:ok, plan} <- Maps.tile_plan(map) do
      selected = selected_tiles(map, plan, params["tiles"])

      Logger.info(
        "Impression de la carte « #{map.name} » : #{length(selected)}/#{length(plan.tiles)} page(s)",
        event: :map_printed,
        map_id: map.id
      )

      conn
      |> put_layout(false)
      |> put_root_layout(false)
      |> render(:map,
        map: Maps.for_print(map),
        plan: plan,
        selected: selected,
        show_grid: params["grid"] == "1" and not map.gridless,
        page_title: "Impression — #{map.name}"
      )
    else
      nil ->
        conn |> put_status(404) |> text("Carte introuvable")

      {:error, :not_calibrated} ->
        conn
        |> put_flash(:error, "Calibrez d'abord la grille de la carte.")
        |> redirect(to: ~p"/maps/#{id}")

      {:error, _} ->
        conn
        |> put_flash(
          :error,
          "Une case ne tient pas sur la page : réduisez les marges ou la taille de case."
        )
        |> redirect(to: ~p"/maps/#{id}")
    end
  end

  # Tuiles cochées (`tiles[]=A1&tiles[]=B2`, ou `tiles=A1,B2`) ; par défaut, celles
  # gardées au calibrage de la map.
  # Le formulaire envoie toujours une valeur vide, pour qu'« aucune case cochée »
  # se distingue de l'absence de choix.
  defp level_tiles(%{} = tiles, level_id), do: tiles[to_string(level_id)]
  defp level_tiles(_tiles, _level_id), do: nil

  defp selected_tiles(map, plan, nil), do: Maps.default_tiles(map, plan)

  defp selected_tiles(_map, plan, tiles) do
    wanted = tiles |> List.wrap() |> Enum.flat_map(&String.split(&1, ",")) |> MapSet.new()
    for t <- plan.tiles, MapSet.member?(wanted, t.label), do: t.label
  end

  def sheet(conn, %{"id" => id}) do
    user = conn.assigns.current_user

    case Tokens.get_sheet(user, id) do
      nil ->
        conn |> put_status(404) |> text("Planche introuvable")

      sheet ->
        arrangement = Tokens.sheet_layout(user, sheet)

        Logger.info(
          "Impression de la planche « #{sheet.name} » : #{length(arrangement.pages)} page(s)",
          event: :sheet_printed,
          sheet_id: sheet.id
        )

        conn
        |> put_layout(false)
        |> put_root_layout(false)
        |> render(:sheet,
          sheet: sheet,
          arrangement: arrangement,
          page_title: "Impression — #{sheet.name}"
        )
    end
  end

  @doc "Cartes D&D : `ids` (séparés par des virgules), `format` (poker, tarot, a6), `paper`."
  def cards(conn, params) do
    user = conn.assigns.current_user

    ids =
      params
      |> Map.get("ids", "")
      |> to_string()
      |> String.split(",", trim: true)
      |> Enum.flat_map(fn id ->
        case Integer.parse(id) do
          {n, ""} -> [n]
          _ -> []
        end
      end)
      |> Enum.take(300)

    format =
      if params["format"] in CardComponents.format_keys(),
        do: params["format"],
        else: CardComponents.default_format()

    paper = if params["paper"] in Paper.keys(), do: params["paper"], else: "a4"
    backs = params["backs"] != "0"
    cards = Cards.get_cards(user, ids)

    Logger.info("Impression de #{length(cards)} carte(s) D&D au format #{format}",
      event: :cards_printed
    )

    conn
    |> put_layout(false)
    |> put_root_layout(false)
    |> render(:cards,
      cards: cards,
      format: format,
      fmt: CardComponents.format(format),
      paper: paper,
      backs: backs,
      page: CardComponents.card_page(paper, CardComponents.format(format)),
      ids: Enum.join(ids, ","),
      page_title: "Impression — cartes D&D"
    )
  end

  @parts ~w(maps tokens npcs items events)

  @doc """
  Impression d'un donjon : pour chaque étage choisi, une page de garde, les
  tuiles de la carte, la planche de jetons et les cartes de PNJ / monstres et
  d'objets magiques (avec leurs dos).
  """
  def dungeon(conn, %{"id" => id} = params) do
    user = conn.assigns.current_user

    case AtelierMj.Dungeons.get_dungeon(user, id) do
      nil ->
        conn |> put_status(404) |> text("Donjon introuvable")

      dungeon ->
        selected_levels =
          case params["levels"] do
            list when is_list(list) -> Enum.map(list, &String.to_integer/1)
            _ -> Enum.map(dungeon.levels, & &1.id)
          end

        parts =
          case params["parts"] do
            list when is_list(list) -> Enum.filter(list, &(&1 in @parts))
            _ -> @parts
          end

        format =
          if params["format"] in CardComponents.format_keys(),
            do: params["format"],
            else: CardComponents.default_format()

        backs = params["backs"] != "0"
        card_page = CardComponents.card_page("a4", CardComponents.format(format))

        levels =
          for level <- dungeon.levels, level.id in selected_levels do
            build_level(user, level, parts, params["tiles"])
          end

        sizes =
          [card_page] ++
            Enum.flat_map(levels, fn l ->
              [l.cover_page] ++
                if(l.plan, do: [l.plan.page], else: []) ++
                if(l.arrangement, do: [l.arrangement.page_size], else: [])
            end)

        events = if "events" in parts, do: AtelierMj.Dungeons.list_events(dungeon), else: []

        # Aide du MJ : une feuille par niveau, au papier de sa map.
        gm_sheets =
          for card <- CardComponents.gm_cards(dungeon, events) do
            paper = if card.data["paper"] in Paper.keys(), do: card.data["paper"], else: "a4"
            %{card: card, page: Paper.dimensions(paper, card.data["orientation"] || "portrait")}
          end

        sizes = sizes ++ Enum.map(gm_sheets, & &1.page)

        Logger.info("Impression du donjon « #{dungeon.name} » (#{length(levels)} étage(s))",
          event: :dungeon_printed
        )

        conn
        |> put_layout(false)
        |> put_root_layout(false)
        |> render(:dungeon,
          dungeon: dungeon,
          levels: levels,
          parts: parts,
          events: events,
          event_cards: CardComponents.event_cards(dungeon, events),
          gm_sheets: gm_sheets,
          selected_levels: selected_levels,
          format: format,
          fmt: CardComponents.format(format),
          backs: backs,
          card_page: card_page,
          sizes: sizes,
          page_title: "Impression — #{dungeon.name}"
        )
    end
  end

  # `tiles` : tuiles cochées par étage (`tiles[12][]=A1`) ; toutes sans choix.
  defp build_level(user, level, parts, tiles) do
    alias AtelierMj.Dungeons

    plan =
      with true <- "maps" in parts,
           %{} = map <- level.map,
           {:ok, plan} <- Maps.tile_plan(map) do
        plan
      else
        _ -> nil
      end

    arrangement =
      if "tokens" in parts do
        sheet = Dungeons.level_sheet(user, level)
        layout = Tokens.sheet_layout(user, sheet)
        if layout.pages != [], do: layout
      end

    npcs = if "npcs" in parts, do: Dungeons.level_cards(user, level, :npc), else: []
    items = if "items" in parts, do: Dungeons.level_cards(user, level, :item), else: []
    tables = if "npcs" in parts, do: Dungeons.level_cards(user, level, :table), else: []

    %{
      level: level,
      map: level.map && Maps.for_print(level.map),
      map_issue:
        cond do
          "maps" not in parts -> nil
          level.map == nil -> "aucune carte"
          plan == nil -> "map non calibrée : tuiles non générées"
          true -> nil
        end,
      plan: plan,
      selected: plan && selected_tiles(level.map, plan, level_tiles(tiles, level.id)),
      arrangement: arrangement,
      cards: Dungeons.put_places(npcs ++ items ++ tables, [level.dungeon_id]),
      npcs: npcs,
      items: items,
      cover_page: Paper.dimensions("a4", "portrait")
    }
  end
end
