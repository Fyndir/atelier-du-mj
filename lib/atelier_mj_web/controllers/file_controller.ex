defmodule AtelierMjWeb.FileController do
  @moduledoc "Sert les images envoyées, uniquement à leur propriétaire."
  use AtelierMjWeb, :controller

  alias AtelierMj.{Campaigns, Cards, Maps, Storage, Tokens}

  def map(conn, %{"id" => id}) do
    serve(conn, Maps.get_map(conn.assigns.current_user, id))
  end

  def token(conn, %{"id" => id}) do
    serve(conn, Tokens.get_token(conn.assigns.current_user, id))
  end

  def card(conn, %{"id" => id}) do
    case Cards.get_card(conn.assigns.current_user, id) do
      %{image_path: rel, image_content_type: type} when is_binary(rel) ->
        serve(conn, %{image_path: rel, content_type: type})

      _ ->
        serve(conn, nil)
    end
  end

  @doc "Page du livre importé (rendue à la demande), pour lire une citation."
  def import_page(conn, %{"id" => id, "page" => page}) do
    with %{} = import <- Campaigns.get_import(conn.assigns.current_user, id),
         {page, ""} <- Integer.parse(page),
         {:ok, rel} <- Campaigns.page_image(import, page) do
      serve(conn, %{image_path: rel, content_type: "image/png"})
    else
      _ -> serve(conn, nil)
    end
  end

  @doc "Couverture d'une campagne importée d'un livre."
  def campaign_cover(conn, %{"id" => id}) do
    case Campaigns.get_campaign(conn.assigns.current_user, id) do
      %{cover_path: rel} when is_binary(rel) ->
        serve(conn, %{image_path: rel, content_type: "image/png"})

      _ ->
        serve(conn, nil)
    end
  end

  @doc "Image choisie pour un donjon (dessus de sa boîte)."
  def dungeon_cover(conn, %{"id" => id}) do
    case AtelierMj.Dungeons.get_dungeon(conn.assigns.current_user, id) do
      %{cover_path: rel} when is_binary(rel) ->
        serve(conn, %{image_path: rel, content_type: MIME.from_path(rel)})

      _ ->
        serve(conn, nil)
    end
  end

  def import_image(conn, %{"id" => id, "key" => key}) do
    with %{} = import <- Campaigns.get_import(conn.assigns.current_user, id),
         {:ok, path} <- Campaigns.image_path(import, key),
         true <- File.regular?(path) do
      conn
      |> put_resp_content_type("image/png", nil)
      |> put_resp_header("cache-control", "private, max-age=86400")
      |> put_resp_header("x-content-type-options", "nosniff")
      |> send_file(200, path)
    else
      _ -> serve(conn, nil)
    end
  end

  def token_back(conn, %{"id" => id}) do
    case Tokens.get_token(conn.assigns.current_user, id) do
      %{back_image_path: rel, back_content_type: type} when is_binary(rel) ->
        serve(conn, %{image_path: rel, content_type: type})

      _ ->
        serve(conn, nil)
    end
  end

  defp serve(conn, nil), do: conn |> send_resp(404, "Introuvable") |> halt()

  defp serve(conn, %{image_path: rel, content_type: type}) do
    case Storage.absolute_path(rel) do
      {:ok, path} ->
        if File.regular?(path) do
          conn
          |> put_resp_content_type(type, nil)
          |> put_resp_header("cache-control", "private, max-age=86400")
          |> put_resp_header("x-content-type-options", "nosniff")
          |> put_resp_header(
            "content-security-policy",
            "default-src 'none'; style-src 'unsafe-inline'"
          )
          |> send_file(200, path)
        else
          send_resp(conn, 404, "Introuvable")
        end

      _ ->
        send_resp(conn, 404, "Introuvable")
    end
  end
end
