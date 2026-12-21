defmodule AtelierMjWeb.ExportController do
  @moduledoc """
  Pages d'export pour l'imprimeur : une pièce par page, aux dimensions exactes
  demandées (`pw` × `ph` pixels à 300 ppp, fond perdu compris). Elles sont
  imprimées en PDF par le navigateur de rendu puis converties en PNG.
  """
  use AtelierMjWeb, :controller

  alias AtelierMj.{Cards, Maps, Orders, Tokens}

  @dpi 300
  @bleed_in 0.125
  # L'anneau des jetons ronds déborde un peu sur le fond perdu, au-delà de la découpe.
  @ring_overlap_in 0.03

  def cards(conn, params) do
    user = conn.assigns.current_user
    {pw, ph} = size(params)
    dungeon_ids = ids(params["events"])

    cards =
      user |> Cards.get_cards(ids(params["ids"])) |> AtelierMj.Dungeons.put_places(dungeon_ids)

    events = Orders.event_cards(user, dungeon_ids, :events)
    gm = Orders.event_cards(user, ids(params["gm"]), :gm)
    # Taille finie de la carte = page moins le fond perdu, en mm.
    w = (pw / @dpi - 2 * @bleed_in) * 25.4
    h = (ph / @dpi - 2 * @bleed_in) * 25.4

    render_export(conn, :cards,
      cards: cards ++ events ++ gm,
      fmt: %{w: Float.round(w, 2), h: Float.round(h, 2)},
      bleed: @bleed_in * 25.4,
      page_in: {pw / @dpi, ph / @dpi}
    )
  end

  def map(conn, %{"id" => id} = params) do
    user = conn.assigns.current_user

    case Maps.get_map(user, id) do
      %{cell_w_px: cw} = map when is_number(cw) ->
        {pw, ph} = size(params)
        {mw, mh} = Orders.map_size_in(map)
        cols = int(params["cols"], 0)
        rows = int(params["rows"], 0)

        tw = float(params["tw"], 10.0)
        th = float(params["th"], 10.0)
        trot = params["trot"] == "1"

        {w, h} = {pw / @dpi, ph / @dpi}
        b = @bleed_in

        # Transformation (SVG, en pouces) qui pose le plateau sur chaque page.
        transforms =
          cond do
            cols > 0 and rows > 0 and trot ->
              # Morceau de tw × th po tourné d'un quart de tour sur la page.
              for r <- 0..(rows - 1), c <- 0..(cols - 1) do
                "translate(#{n(w / 2)} #{n(h / 2)}) rotate(90) " <>
                  "translate(#{n(-(tw + 2 * b) / 2)} #{n(-(th + 2 * b) / 2)}) " <>
                  "translate(#{n(-c * tw + b)} #{n(-r * th + b)})"
              end

            cols > 0 and rows > 0 ->
              for r <- 0..(rows - 1),
                  c <- 0..(cols - 1),
                  do: "translate(#{n(-c * tw + b)} #{n(-r * th + b)})"

            params["rotate"] == "1" ->
              [
                "translate(#{n(w / 2)} #{n(h / 2)}) rotate(90) translate(#{n(-mw / 2)} #{n(-mh / 2)})"
              ]

            true ->
              ["translate(#{n((w - mw) / 2)} #{n((h - mh) / 2)})"]
          end

        # Morceaux de l'image recollés sans les colonnes et lignes écartées.
        fx = map.cell_size_in / map.cell_w_px
        fy = map.cell_size_in / map.cell_h_px

        blocks =
          case Maps.board(map) do
            nil ->
              [%{src_x: 0, src_y: 0, w: map.width_px, h: map.height_px, dst_x: 0, dst_y: 0}]

            board ->
              Maps.board_blocks(board)
          end
          |> Enum.map(fn b ->
            %{
              left: b.dst_x * fx,
              top: b.dst_y * fy,
              width: b.w * fx,
              height: b.h * fy,
              src_left: 0.0 - b.src_x * fx,
              src_top: 0.0 - b.src_y * fy
            }
          end)

        render_export(conn, :map,
          map: map,
          map_in: {mw, mh},
          image_in: {map.width_px * fx, map.height_px * fy},
          blocks: blocks,
          transforms: transforms,
          page_in: {pw / @dpi, ph / @dpi}
        )

      _ ->
        conn |> put_status(404) |> text("Plan introuvable ou non calibré")
    end
  end

  def tokens(conn, params) do
    user = conn.assigns.current_user
    {pw, ph} = size(params)

    tokens =
      params["ids"]
      |> ids()
      |> Enum.map(&Tokens.get_token(user, &1))
      |> Enum.reject(&is_nil/1)

    render_export(conn, :tokens,
      tokens: tokens,
      page_in: {pw / @dpi, ph / @dpi},
      ring_inset: @bleed_in - @ring_overlap_in
    )
  end

  # Planches prédécoupées sur mesure : recto puis verso de chaque planche, les
  # jetons placés comme le tracé de découpe (`Orders.Punchout`).
  def punchouts(conn, params) do
    user = conn.assigns.current_user
    {pw, ph} = size(params)

    items =
      params["items"]
      |> to_string()
      |> String.split(",", trim: true)
      |> Enum.flat_map(fn pair ->
        with [id, q] <- String.split(pair, ":"),
             {id, ""} <- Integer.parse(id),
             {q, ""} when q in 1..2000 <- Integer.parse(q),
             %{} = t <- Tokens.get_token(user, id),
             do: [{t, q}],
             else: (_ -> [])
      end)
      |> Enum.take(200)

    render_export(conn, :punchouts,
      sheets: AtelierMj.Orders.Punchout.layout(items),
      bleed: AtelierMj.Orders.Punchout.bleed(),
      ring_inset: AtelierMj.Orders.Punchout.bleed() - @ring_overlap_in,
      page_in: {pw / @dpi, ph / @dpi}
    )
  end

  def box(conn, params) do
    user = conn.assigns.current_user
    {pw, ph} = size(params)

    case Orders.get_order(user, params["order"]) do
      nil ->
        conn |> put_status(404) |> text("Commande introuvable")

      order ->
        cover =
          case Orders.contents(user, order.subject, order.subject_id) do
            {:ok, %{cover: rel, cover_source: {:dungeon, id}}} when is_binary(rel) ->
              "/files/dungeons/#{id}/cover"

            {:ok, %{cover: rel, cover_source: {:campaign, id}}} when is_binary(rel) ->
              "/files/campaigns/#{id}/cover"

            _ ->
              nil
          end

        render_export(conn, :box, order: order, cover: cover, page_in: {pw / @dpi, ph / @dpi})
    end
  end

  defp render_export(conn, template, assigns) do
    conn
    |> put_layout(false)
    |> put_root_layout(false)
    |> put_view(AtelierMjWeb.ExportHTML)
    |> render(template, assigns)
  end

  defp n(v), do: :erlang.float_to_binary(v * 1.0, decimals: 4)

  defp float(v, default) do
    case Float.parse(to_string(v)) do
      {n, ""} when n > 0 and n < 100 -> n
      _ -> default
    end
  end

  defp size(params), do: {int(params["pw"], 825), int(params["ph"], 1125)}

  defp int(v, default) do
    case Integer.parse(to_string(v)) do
      {n, ""} when n > 0 and n < 20_000 -> n
      _ -> default
    end
  end

  defp ids(nil), do: []

  defp ids(str) do
    str
    |> to_string()
    |> String.split(",", trim: true)
    |> Enum.flat_map(fn s ->
      case Integer.parse(s) do
        {n, ""} -> [n]
        _ -> []
      end
    end)
    |> Enum.take(500)
  end
end
