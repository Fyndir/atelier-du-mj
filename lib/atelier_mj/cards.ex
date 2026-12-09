defmodule AtelierMj.Cards do
  @moduledoc "Cartes D&D 2024 d'un utilisateur (monstres, sorts, objets magiques)."
  import Ecto.Query
  require Logger

  alias AtelierMj.Repo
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

  def delete_card(card), do: Repo.delete(card)

  def duplicate_card(user, card) do
    create_card(user, %{
      kind: card.kind,
      name: "#{card.name} (copie)",
      data: card.data,
      source_url: card.source_url
    })
  end
end
