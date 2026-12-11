defmodule AtelierMj.Cards do
  @moduledoc "Cartes D&D 2024 d'un utilisateur (monstres, sorts, objets magiques)."
  import Ecto.Query
  require Logger

  alias AtelierMj.{Repo, Storage}
  alias AtelierMj.Cards.Card

  def list_cards(user, kind \\ nil) do
    Card
    |> where([c], c.user_id == ^user.id)
    |> then(fn q -> if kind, do: where(q, [c], c.kind == ^kind), else: q end)
    |> order_by([c], asc: c.kind, asc: c.name)
    |> Repo.all()
  end

  def get_card(user, id), do: Repo.get_by(Card, id: id, user_id: user.id)

  def get_cards(user, ids) do
    cards = Repo.all(from c in Card, where: c.user_id == ^user.id and c.id in ^ids)
    by_id = Map.new(cards, &{&1.id, &1})
    ids |> Enum.map(&by_id[&1]) |> Enum.reject(&is_nil/1)
  end

  @doc "Carte vierge d'un type donné."
  def new_card(kind), do: %Card{kind: kind, name: "", data: Card.normalize(kind, %{})}

  def change_card(card, attrs \\ %{}), do: Card.changeset(card, attrs)

  def create_card(user, attrs) do
    with {:ok, card} <- %Card{user_id: user.id} |> Card.changeset(attrs) |> Repo.insert() do
      Logger.info("Carte créée « #{card.name} » (#{card.kind})", event: :card_created)
      {:ok, card}
    end
  end

  def update_card(card, attrs), do: card |> Card.changeset(attrs) |> Repo.update()

  @doc "Rattache des tableaux de référence à une carte (sans doublon)."
  def link_tables(%Card{} = card, ids) do
    card
    |> Ecto.Changeset.change(table_ids: Enum.uniq((card.table_ids || []) ++ ids))
    |> Repo.update()
  end

  @doc "Tableaux de référence d'une carte, dans l'ordre."
  def tables_of(user, %Card{table_ids: ids}) when is_list(ids) and ids != [],
    do: get_cards(user, ids)

  def tables_of(_user, _card), do: []

  def delete_card(card) do
    with {:ok, card} <- Repo.delete(card) do
      if card.image_path, do: Storage.delete(card.image_path)
      {:ok, card}
    end
  end

  @doc "Ajoute ou remplace l'illustration du dos de la carte."
  def set_image(%Card{} = card, tmp_path, credit \\ %{}) do
    with {:ok, rel, info} <- Storage.store_image(tmp_path, card.user_id, :cards),
         {:ok, updated} <-
           card
           |> Card.image_changeset(%{
             image_path: rel,
             image_content_type: info.content_type,
             image_credit: credit[:credit],
             image_source_url: credit[:source_url],
             image_focus: nil
           })
           |> Repo.update() do
      if card.image_path, do: Storage.delete(card.image_path)
      Logger.info("Illustration ajoutée à « #{card.name} »", event: :card_image_set)
      auto_focus(updated)
    end
  end

  @doc "Télécharge une illustration trouvée (licence libre) et l'attache à la carte."
  def set_image_from_search(%Card{} = card, %AtelierMj.Cards.ImageSearch.Result{} = result) do
    alias AtelierMj.Cards.ImageSearch

    with {:ok, path} <- ImageSearch.download(result) do
      try do
        set_image(card, path, %{
          credit: ImageSearch.credit(result),
          source_url: result.landing_url || result.url
        })
      after
        File.rm(path)
      end
    end
  end

  @doc """
  Cadrage de l'illustration au dos : point gardé au centre (x, y entre 0 et 1)
  et zoom (1 à 4 ; sans zoom donné, celui déjà choisi est gardé).
  """
  def set_image_focus(%Card{} = card, x, y, zoom \\ nil) do
    zoom = zoom || (card.image_focus || %{})["zoom"] || 1.0

    focus = %{
      "x" => Float.round(clamp01(x), 4),
      "y" => Float.round(clamp01(y), 4),
      "zoom" => Float.round((zoom * 1.0) |> max(1.0) |> min(4.0), 2)
    }

    card |> Card.image_changeset(%{image_focus: focus}) |> Repo.update()
  end

  @doc """
  Cadrage automatique de l'illustration au dos (sujet, tête d'une silhouette
  debout) ; sans effet si l'image ne peut pas être lue.
  """
  def auto_focus(%Card{image_path: nil} = card), do: {:ok, card}

  def auto_focus(%Card{} = card) do
    with true <- card.image_content_type != "image/svg+xml",
         {:ok, abs} <- Storage.absolute_path(card.image_path),
         {:ok, info} <- AtelierMj.ImageInfo.read(abs),
         %{} = focus <- AtelierMj.Tokens.Framing.card_focus(abs, info.width, info.height) do
      card |> Card.image_changeset(%{image_focus: focus}) |> Repo.update()
    else
      _ -> {:ok, card}
    end
  end

  defp clamp01(v), do: (v * 1.0) |> max(0.0) |> min(1.0)

  def remove_image(%Card{image_path: nil} = card), do: {:ok, card}

  def remove_image(%Card{} = card) do
    with {:ok, updated} <-
           card
           |> Card.image_changeset(%{
             image_path: nil,
             image_content_type: nil,
             image_credit: nil,
             image_source_url: nil,
             image_focus: nil
           })
           |> Repo.update() do
      Storage.delete(card.image_path)
      {:ok, updated}
    end
  end

  def duplicate_card(user, card) do
    create_card(user, %{
      kind: card.kind,
      name: "#{card.name} (copie)",
      data: card.data,
      source_url: card.source_url,
      image_fit: card.image_fit
    })
  end
end
