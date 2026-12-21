defmodule AtelierMj.Campaigns.Corrections do
  @moduledoc """
  Corrections d'un livre, réappliquées à chaque import : ce que le scan ne
  laisse pas lire (chiffre effacé, tableau découpé, portrait sans légende).

  Elles sont hors du dépôt, avec les fichiers de l'application :
  `corrections/<utilisateur>/<empreinte du PDF>/corrections.json` et ses images.

      {
        "cards":  [{"name": "Scylla", "kind": "monster", "data": {"hp": "…"},
                    "rename": "…", "base": "Minotaure", "image": "scylla.png" | false,
                    "credit": "…", "source_url": "…", "plain_back": false}],
        "levels": [{"dungeon": "Praxys", "level": "niveau 1", "rename": "…",
                    "creatures": {"Gygan": 6}, "gridless": true, "play_cell": 0.02}],
        "events": [{"dungeon": "Praxys", "title": "S3. Cuisines",
                    "creatures": {"Cyclope": 0}, "level": "niveau 2", "x": 0.4, "y": 0.2,
                    "places": [{"level": "niveau 1", "x": 0.5, "y": 0.9}]}]
      }

  Tout est facultatif sauf le nom qui désigne la fiche, le niveau ou le point
  d'intérêt. `data` remplace les champs cités de la fiche ; les nombres de
  créatures sont les totaux voulus (0 les retire). Un point d'intérêt peut
  changer d'étage (`level`, ses créatures le suivent), de position (`x`, `y`,
  `null` pour le retirer du plan) et figurer sur d'autres plans (`places`).
  Un niveau peut avoir un plan sans grille et sa taille de case en jeu ; ses
  nombres de créatures, appliqués après les points d'intérêt, sont ceux de sa
  planche de jetons.
  """
  import Ecto.Query
  require Logger

  alias AtelierMj.{Cards, Dungeons, Maps, Repo, Storage, Tokens}
  alias AtelierMj.Campaigns.Analyzer
  alias AtelierMj.Cards.Card

  @doc "Dossier des corrections du livre `pdf` pour cet utilisateur."
  def dir(user, pdf) do
    hash =
      pdf
      |> File.stream!(65_536)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()
      |> Base.encode16(case: :lower)
      |> binary_part(0, 32)

    Path.join([Storage.root(), "corrections", to_string(user.id), hash])
  end

  @doc """
  Applique les corrections du dossier à la campagne. Rend les avertissements :
  une correction sans cible, ou impossible, n'arrête pas les autres.
  """
  def apply_to(user, campaign, dir) do
    with {:ok, json} <- File.read(Path.join(dir, "corrections.json")),
         {:ok, %{} = fixes} <- Jason.decode(json) do
      warnings =
        cards(user, fixes["cards"] || [], dir) ++
          each(fixes["levels"], &rename_level(user, campaign, &1)) ++
          each(fixes["events"], &event(user, campaign, &1)) ++
          each(fixes["levels"], &level(user, campaign, &1))

      Logger.info("Corrections du livre appliquées (#{length(warnings)} non appliquée(s))",
        event: :corrections_applied
      )

      warnings
    else
      {:error, :enoent} -> []
      _ -> ["Fichier de corrections du livre illisible."]
    end
  end

  defp each(list, fun) do
    Enum.flat_map(list || [], fn fix ->
      try do
        case fun.(fix) do
          {:warn, message} -> [message]
          _ -> []
        end
      rescue
        e ->
          Logger.warning("Correction en échec : #{Exception.message(e)}")
          ["Correction impossible : « #{fix["name"] || fix["title"] || fix["level"]} »."]
      end
    end)
  end

  # Les fiches d'abord, puis les PNJ qui en reprennent une, puis leurs propres
  # corrections (leur portrait remplace l'image héritée).
  defp cards(user, fixes, dir) do
    {own, named} = Enum.split_with(fixes, &(&1["kind"] != "minor_npc"))
    warnings = each(own, &card(user, &1, dir))

    bases = for fix <- own, c = find_card(user, fix), do: c.id

    for child <-
          Repo.all(from c in Card, where: c.user_id == ^user.id and c.base_card_id in ^bases) do
      Cards.set_base(child, Cards.get_card(user, child.base_card_id))
    end

    warnings ++ each(named, &card(user, &1, dir))
  end

  defp card(user, fix, dir) do
    case find_card(user, fix) do
      nil ->
        {:warn, "Correction sans fiche : « #{fix["name"]} »."}

      card ->
        card = if fix["base"], do: rebase(user, card, fix["base"]), else: card

        {:ok, card} =
          card
          |> Ecto.Changeset.change(
            data: Map.merge(card.data, fix["data"] || %{}),
            name: fix["rename"] || card.name
          )
          |> Repo.update()

        card =
          if is_boolean(fix["plain_back"]),
            do: card |> Ecto.Changeset.change(plain_back: fix["plain_back"]) |> Repo.update!(),
            else: card

        # `false` : l'image rattachée n'est pas la sienne (ornement de la page).
        if fix["image"] == false do
          # Le jeton d'abord : il se compare à l'image encore présente.
          Tokens.reset_from_card(card)
          {:ok, _} = Cards.remove_image(card)
        end

        if is_binary(fix["image"]) do
          {:ok, _} =
            Cards.set_image(card, Path.join(dir, Path.basename(fix["image"])), %{
              credit: fix["credit"],
              source_url: fix["source_url"]
            })
        end
    end
  end

  defp rebase(user, card, name) do
    {:ok, card} = Cards.set_base(card, find_card(user, %{"name" => name, "base" => true}))
    card
  end

  # La fiche la plus récente de ce nom (celle de l'import en cours), sous son
  # nom lu ou déjà corrigé.
  defp find_card(user, fix) do
    names = for n <- [fix["name"], fix["rename"]], n, do: Analyzer.normalize_name(n)

    from(c in Card, where: c.user_id == ^user.id, order_by: [desc: c.id])
    |> Repo.all()
    |> Enum.find(fn c ->
      Analyzer.normalize_name(c.name) in names and
        (fix["kind"] == nil or c.kind == fix["kind"]) and
        not (fix["base"] == true and c.kind == "minor_npc")
    end)
  end

  # Les niveaux prennent leur nom avant que les points d'intérêt ne les
  # désignent ; leurs créatures attendent que ceux-ci soient placés.
  defp rename_level(user, campaign, %{"rename" => name} = fix) when is_binary(name) do
    with %{} = dungeon <- find_dungeon(user, campaign, fix["dungeon"]),
         %{} = level <- Enum.find(dungeon.levels, &(&1.name == fix["level"])) do
      {:ok, _} = Dungeons.rename_level(level, name)
    end
  end

  defp rename_level(_user, _campaign, _fix), do: :ok

  defp level(user, campaign, fix) do
    with %{} = dungeon <- find_dungeon(user, campaign, fix["dungeon"]),
         %{} = level <- Enum.find(dungeon.levels, &(&1.name in [fix["level"], fix["rename"]])) do
      if fix["rename"] && level.name != fix["rename"],
        do: {:ok, _} = Dungeons.rename_level(level, fix["rename"])

      if is_number(fix["play_cell"]),
        do: {:ok, _} = Dungeons.set_play_cell(level, fix["play_cell"])

      if is_boolean(fix["gridless"]) and level.map_id,
        do: {:ok, _} = Maps.set_gridless(Maps.get_map(user, level.map_id), fix["gridless"])

      on_sheet = Map.new(Dungeons.level_sheet(user, level).items, &{&1.token_id, &1.quantity})

      missing(user, fix, fn card, count ->
        token = Tokens.token_for_card(card)
        there = (token && on_sheet[token.id]) || 0
        Dungeons.shift_creature(user, level.id, card, count - there)
      end)
    else
      _ -> {:warn, "Correction sans niveau : « #{fix["dungeon"]} — #{fix["level"]} »."}
    end
  end

  defp event(user, campaign, fix) do
    with %{} = dungeon <- find_dungeon(user, campaign, fix["dungeon"]),
         %{} = event <- Enum.find(Dungeons.list_events(dungeon), &(&1.title == fix["title"])),
         {:ok, event} <- move_event(dungeon, event, fix) do
      missing(user, fix, fn card, count ->
        {:ok, _} = Dungeons.set_event_creature(user, event, card.id, count)
      end)
    else
      _ -> {:warn, "Correction sans point d'intérêt : « #{fix["title"]} »."}
    end
  end

  defp move_event(dungeon, event, fix) do
    level = fn name -> Enum.find(dungeon.levels, &(&1.name == name)) end

    with {:ok, event} <-
           (case fix["level"] && level.(fix["level"]) do
              %{id: id} -> Dungeons.update_event(event, %{"level_id" => id})
              _ -> {:ok, event}
            end),
         {:ok, event} <-
           if(Map.has_key?(fix, "x"),
             do: Dungeons.place_event(event, fix["x"], fix["y"]),
             else: {:ok, event}
           ) do
      for place <- fix["places"] || [], %{id: id} <- [level.(place["level"])] do
        Dungeons.add_event_level(event, id)
        Dungeons.place_event_on(event, id, place["x"], place["y"])
      end

      {:ok, event}
    end
  end

  defp missing(user, fix, fun) do
    unknown =
      for {name, count} <- fix["creatures"] || %{},
          card = find_card(user, %{"name" => name}) || name,
          is_binary(card) or is_nil(fun.(card, count)),
          do: name

    if unknown != [], do: {:warn, "Corrections : fiche inconnue (#{Enum.join(unknown, ", ")})."}
  end

  defp find_dungeon(user, campaign, name) do
    wanted = Analyzer.normalize_name(name || "")

    found =
      Enum.find(Dungeons.list_dungeons(user), fn d ->
        d.campaign_id == campaign.id and Analyzer.normalize_name(d.name) == wanted
      end)

    found && Dungeons.get_dungeon(user, found.id)
  end
end
