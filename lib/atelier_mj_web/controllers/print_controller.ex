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
      Logger.info("Impression de la carte « #{map.name} » : #{length(plan.tiles)} page(s)",
        event: :map_printed,
        map_id: map.id
      )

      conn
      |> put_layout(false)
      |> put_root_layout(false)
      |> render(:map,
        map: map,
        plan: plan,
        show_grid: params["grid"] == "1",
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
      if params["format"] in CardComponents.format_keys(), do: params["format"], else: "poker"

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
      page: Paper.dimensions(paper, "portrait"),
      ids: Enum.join(ids, ","),
      page_title: "Impression — cartes D&D"
    )
  end
end
